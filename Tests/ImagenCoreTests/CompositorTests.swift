import CoreGraphics
import XCTest
@testable import ImagenCore

final class CompositorTests: XCTestCase {
    func solid(_ width: Int, _ height: Int, red: UInt8, green: UInt8, blue: UInt8) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    func pixel(_ image: CGImage, _ col: Int, _ row: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -col, y: -(image.height - 1 - row), width: image.width, height: image.height))
        return bytes
    }

    func testCropRectAddsMarginAndAlignsTo16() {
        let bounds = CGRect(x: 100, y: 100, width: 50, height: 50)
        let crop = Compositor.cropRect(maskBounds: bounds, imageSize: CGSize(width: 1000, height: 1000))
        XCTAssertTrue(crop.contains(bounds))
        XCTAssertGreaterThan(crop.width, bounds.width)
        for value in [crop.minX, crop.minY, crop.width, crop.height] {
            XCTAssertEqual(Int(value) % 16, 0)
        }
    }

    func testCropRectClampedAtImageEdge() {
        let image = CGSize(width: 1000, height: 800)
        let crop = Compositor.cropRect(maskBounds: CGRect(x: 0, y: 0, width: 1000, height: 800), imageSize: image)
        XCTAssertTrue(CGRect(origin: .zero, size: image).contains(crop))
        let corner = Compositor.cropRect(maskBounds: CGRect(x: 960, y: 760, width: 40, height: 40), imageSize: image)
        XCTAssertTrue(CGRect(origin: .zero, size: image).contains(corner))
        XCTAssertTrue(corner.contains(CGRect(x: 960, y: 760, width: 40, height: 40)))
    }

    func testWholeImageMaskCropsWholeImage() {
        let image = CGSize(width: 1024, height: 768)
        let crop = Compositor.cropRect(maskBounds: CGRect(origin: .zero, size: image), imageSize: image)
        XCTAssertEqual(crop, CGRect(origin: .zero, size: image))
    }

    func testTinyMaskStillGetsMinimumCrop() {
        let crop = Compositor.cropRect(maskBounds: CGRect(x: 500, y: 500, width: 2, height: 2),
                                       imageSize: CGSize(width: 1000, height: 1000))
        XCTAssertGreaterThanOrEqual(crop.width, 64)
        XCTAssertGreaterThanOrEqual(crop.height, 64)
        XCTAssertTrue(crop.contains(CGRect(x: 500, y: 500, width: 2, height: 2)))
        let corner = Compositor.cropRect(maskBounds: CGRect(x: 0, y: 0, width: 2, height: 2),
                                         imageSize: CGSize(width: 1000, height: 1000))
        XCTAssertGreaterThanOrEqual(corner.width, 64)
        XCTAssertEqual(corner.minX, 0)
    }

    func testImageSmallerThanMinimumClampsToImage() {
        let crop = Compositor.cropRect(maskBounds: CGRect(x: 10, y: 10, width: 2, height: 2),
                                       imageSize: CGSize(width: 40, height: 50))
        XCTAssertEqual(crop, CGRect(x: 0, y: 0, width: 40, height: 50))
    }

    func testModelSizeKeepsAspectAndMultipleOf16() {
        let size = Compositor.modelSize(for: CGSize(width: 1600, height: 800), side: 1024)
        XCTAssertEqual(Int(size.width) % 16, 0)
        XCTAssertEqual(Int(size.height) % 16, 0)
        XCTAssertEqual(size.width, 1440, accuracy: 16)
        XCTAssertEqual(size.width / size.height, 2, accuracy: 0.05)
        XCTAssertLessThanOrEqual(size.width * size.height, 1024 * 1024)
    }

    func testModelSizeNeverUpscalesSmallCrops() {
        XCTAssertEqual(Compositor.modelSize(for: CGSize(width: 320, height: 320), side: 1024), CGSize(width: 320, height: 320))
        XCTAssertEqual(Compositor.modelSize(for: CGSize(width: 330, height: 20), side: 1024), CGSize(width: 320, height: 16))
    }

    func testBlendKeepsSizeAndOutsidePixels() throws {
        let width = 6000, height = 4000
        let original = solid(width, height, red: 10, green: 20, blue: 30)
        let stroke = BrushStroke(points: [CGPoint(x: 3000, y: 2000)], radius: 100, erases: false)
        let mask = try Mask.render([stroke], size: CGSize(width: width, height: height))
        let bounds = try XCTUnwrap(Mask.bounds(of: mask))
        let crop = Compositor.cropRect(maskBounds: bounds, imageSize: CGSize(width: width, height: height))
        let patch = solid(Int(crop.width), Int(crop.height), red: 200, green: 100, blue: 50)
        let out = try Compositor.blend(original: original, patch: patch, at: crop, mask: mask, featherPixels: 8)
        XCTAssertEqual(out.width, 6000)
        XCTAssertEqual(out.height, 4000)
        XCTAssertEqual(pixel(out, 100, 100), pixel(original, 100, 100))
        XCTAssertEqual(pixel(out, 3000, 2000 + 140), pixel(original, 3000, 2140))
        XCTAssertEqual(pixel(out, 5999, 3999), pixel(original, 5999, 3999))
        XCTAssertEqual(pixel(out, 3000, 2000), pixel(patch, 3000 - Int(crop.minX), 2000 - Int(crop.minY)))
    }

    func testBlendScalesModelSizedPatchToCrop() throws {
        let original = solid(400, 300, red: 0, green: 0, blue: 0)
        let stroke = BrushStroke(points: [CGPoint(x: 200, y: 150)], radius: 40, erases: false)
        let mask = try Mask.render([stroke], size: CGSize(width: 400, height: 300))
        let crop = Compositor.cropRect(maskBounds: try XCTUnwrap(Mask.bounds(of: mask)), imageSize: CGSize(width: 400, height: 300))
        let patch = solid(128, 128, red: 255, green: 255, blue: 255)
        let out = try Compositor.blend(original: original, patch: patch, at: crop, mask: mask, featherPixels: 6)
        XCTAssertEqual(pixel(out, 200, 150), [255, 255, 255, 255])
        XCTAssertEqual(pixel(out, 5, 5), [0, 0, 0, 255])
    }

    func testBlendThrowsInsteadOfReturningTheOriginalUnchanged() throws {
        let original = solid(400, 300, red: 0, green: 0, blue: 0)
        let stroke = BrushStroke(points: [CGPoint(x: 200, y: 150)], radius: 40, erases: false)
        let mask = try Mask.render([stroke], size: CGSize(width: 400, height: 300))
        let patch = solid(64, 64, red: 255, green: 255, blue: 255)
        // A crop that lies outside the image leaves nothing to blend: a silent no-op edit must be an error.
        XCTAssertThrowsError(try Compositor.blend(original: original, patch: patch, at: CGRect(x: 500, y: 500, width: 64, height: 64),
                                                  mask: mask, featherPixels: 4)) { error in
            XCTAssertEqual(error as? CompositeError, .failed)
        }
    }
}
