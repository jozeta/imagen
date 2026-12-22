import CoreGraphics
import XCTest
@testable import ImagenCore

/// The mask as layers: brush strokes and selected regions applied in order into one 8-bit mask. A strokes-only mask is
/// the brush's mask, byte for byte.
final class MaskLayerTests: XCTestCase {
    /// The brush-only renderer as it was before mask layers (kept here as the reference).
    static func oldRender(_ strokes: [BrushStroke], size: CGSize) throws -> CGImage {
        let width = Int(size.width), height = Int(size.height)
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            throw MaskError.empty
        }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setAllowsAntialiasing(false)
        for stroke in strokes where !stroke.points.isEmpty && stroke.radius > 0 {
            let value: CGFloat = stroke.erases ? 0 : 1
            ctx.setFillColor(gray: value, alpha: 1)
            ctx.setStrokeColor(gray: value, alpha: 1)
            ctx.setLineWidth(stroke.radius * 2)
            if stroke.points.count == 1, let point = stroke.points.first {
                ctx.fillEllipse(in: CGRect(x: point.x - stroke.radius, y: point.y - stroke.radius,
                                           width: stroke.radius * 2, height: stroke.radius * 2))
            } else {
                ctx.addLines(between: stroke.points)
                ctx.strokePath()
            }
        }
        guard let image = ctx.makeImage(), Mask.bounds(of: image) != nil else { throw MaskError.empty }
        return image
    }

    static func bytes(_ mask: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: mask.width * mask.height)
        bytes.withUnsafeMutableBytes { buffer in
            let ctx = Mask.greyContext(width: mask.width, height: mask.height, data: buffer.baseAddress)!
            ctx.draw(mask, in: CGRect(x: 0, y: 0, width: mask.width, height: mask.height))
        }
        return bytes
    }

    /// A region over the cells `isIn` picks, clicked at its centre, on an image of `size`.
    static func region(_ size: CGSize, _ isIn: @escaping (Int, Int) -> Bool) throws -> RegionMask {
        try XCTUnwrap(RegionMask(point: CGPoint(x: size.width / 2, y: size.height / 2), imageSize: size,
                                 logits: [RegionMaskTests.grid(isIn)], scores: [0.9]))
    }

    static let strokeFixtures: [[BrushStroke]] = [
        [BrushStroke(points: [CGPoint(x: 50, y: 50)], radius: 10, erases: false)],
        [BrushStroke(points: [CGPoint(x: 50, y: 50)], radius: 30, erases: false),
         BrushStroke(points: [CGPoint(x: 50, y: 50)], radius: 10, erases: true)],
        [BrushStroke(points: [CGPoint(x: 10, y: 10), CGPoint(x: 80, y: 30), CGPoint(x: 40, y: 90)], radius: 7, erases: false),
         BrushStroke(points: [CGPoint(x: 0, y: 50), CGPoint(x: 100, y: 50)], radius: 3, erases: true),
         BrushStroke(points: [CGPoint(x: 70.5, y: 70.25)], radius: 12.5, erases: false)],
    ]

    func testStrokesOnlyRenderByteForByteAsBefore() throws {
        for (index, strokes) in Self.strokeFixtures.enumerated() {
            for size in [CGSize(width: 100, height: 100), CGSize(width: 137, height: 91)] {
                let old = Self.bytes(try Self.oldRender(strokes, size: size))
                XCTAssertEqual(Self.bytes(try Mask.render(strokes, size: size)), old, "fixture \(index) at \(size)")
                XCTAssertEqual(Self.bytes(try Mask.render(strokes.map(MaskLayer.stroke), size: size)), old,
                               "fixture \(index) at \(size), as layers")
            }
        }
    }

    func testLayersApplyInOrder() throws {
        let size = CGSize(width: 256, height: 256)
        // Paint region: cells 64..<192 (pixels 64..<192 at 256², dilated by 3).
        let paint = try Self.region(size) { (64..<192).contains($0) && (64..<192).contains($1) }
        // Erase region: the left half of the paint region's rows 100..<120.
        let erase = try Self.region(size) { (0..<128).contains($0) && (100..<120).contains($1) }
        let stroke = BrushStroke(points: [CGPoint(x: 160, y: 160)], radius: 8, erases: true)
        let mask = Self.bytes(try Mask.render([.region(paint, erases: false), .stroke(stroke), .region(erase, erases: true)],
                                              size: size))
        XCTAssertEqual(mask[80 * 256 + 80], 255, "painted")
        XCTAssertEqual(mask[160 * 256 + 160], 0, "the erasing stroke")
        XCTAssertEqual(mask[110 * 256 + 100], 0, "the erasing region")
        XCTAssertEqual(mask[110 * 256 + 150], 255, "right of the erasing region")
        XCTAssertEqual(mask[10 * 256 + 10], 0)
        // In another order the later paint wins.
        let again = Self.bytes(try Mask.render([.region(erase, erases: true), .region(paint, erases: false)], size: size))
        XCTAssertEqual(again[110 * 256 + 100], 255)
    }

    func testPaintRegionsAreDilatedAndErasingOnesAreNot() throws {
        let size = CGSize(width: 1024, height: 1024)   // dilation 4
        let paint = try Self.region(size) { (64..<192).contains($0) && (64..<192).contains($1) }
        let painted = Self.bytes(try Mask.render([.region(paint, erases: false)], size: size))
        XCTAssertEqual(painted, paint.rasterize(width: 1024, height: 1024, dilation: 4))
        XCTAssertEqual(painted[512 * 1024 + 254], 255, "4 px outside the undilated edge (x = 256)")
        XCTAssertEqual(painted[512 * 1024 + 251], 0)

        let erase = try Self.region(size) { (0..<128).contains($0) && (0..<256).contains($1) }
        let mask = Self.bytes(try Mask.render([.region(paint, erases: false), .region(erase, erases: true)], size: size))
        XCTAssertEqual(mask[512 * 1024 + 511], 0, "erased up to the edge (x = 512)")
        XCTAssertEqual(mask[512 * 1024 + 512], 255, "not dilated: the kept part's pixels next to it stay")
    }

    func testEverythingErasedIsEmpty() throws {
        let size = CGSize(width: 256, height: 256)
        let paint = try Self.region(size) { (64..<192).contains($0) && (64..<192).contains($1) }
        let erase = try Self.region(size) { _, _ in true }
        XCTAssertThrowsError(try Mask.render([.region(paint, erases: false), .region(erase, erases: true)], size: size)) {
            XCTAssertEqual($0 as? MaskError, .empty)
        }
        XCTAssertThrowsError(try Mask.render([MaskLayer](), size: size)) { XCTAssertEqual($0 as? MaskError, .empty) }
        XCTAssertThrowsError(try Mask.render([.region(erase, erases: true)], size: size)) {
            XCTAssertEqual($0 as? MaskError, .empty)
        }
    }

    func testWhichLayersPaint() throws {
        let region = try Self.region(CGSize(width: 64, height: 64)) { _, _ in true }
        XCTAssertTrue(MaskLayer.stroke(BrushStroke(points: [.zero], radius: 4, erases: false)).paints)
        XCTAssertFalse(MaskLayer.stroke(BrushStroke(points: [.zero], radius: 4, erases: true)).paints)
        XCTAssertTrue(MaskLayer.region(region, erases: false).paints)
        XCTAssertFalse(MaskLayer.region(region, erases: true).paints)
    }

    func testARequestTakesLayersOrStrokes() throws {
        let stroke = BrushStroke(points: [CGPoint(x: 5, y: 5)], radius: 4, erases: false)
        let region = try Self.region(CGSize(width: 64, height: 64)) { _, _ in true }
        let strokes = JobRequest(task: .replace, style: .standard, prompt: "x", strokes: [stroke])
        XCTAssertEqual(strokes.maskLayers, [.stroke(stroke)])
        XCTAssertEqual(strokes.strokes, [stroke])
        let layers = JobRequest(task: .replace, style: .standard, prompt: "x", strokes: [stroke],
                                maskLayers: [.region(region, erases: false), .stroke(stroke)])
        XCTAssertEqual(layers.maskLayers, [.region(region, erases: false), .stroke(stroke)], "layers win")
        XCTAssertEqual(layers.strokes, [stroke], "the stroke layers")
    }
}
