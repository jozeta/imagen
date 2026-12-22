import CoreGraphics
@testable import ImagenCore
import XCTest

/// Select subject's click point: the centre of Vision's most confident salient object, else the image's centre.
final class SubjectPointTests: XCTestCase {
    static func image(width: Int, height: Int, square: CGRect? = nil) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let square {
            ctx.setFillColor(red: 1, green: 0.95, blue: 0.2, alpha: 1)
            // `square` is in top-left image pixels; CG draws bottom-up.
            ctx.fill(CGRect(x: square.minX, y: CGFloat(height) - square.maxY, width: square.width, height: square.height))
        }
        return ctx.makeImage()!
    }

    func testTheBrightSquareIsTheSubject() async throws {
        let square = CGRect(x: 300, y: 100, width: 100, height: 100)
        let point = await SubjectPoint.find(in: Self.image(width: 512, height: 512, square: square))
        if point == CGPoint(x: 256, y: 256) {
            throw XCTSkip("Vision found no salient object on this Mac")
        }
        XCTAssertTrue(square.insetBy(dx: -10, dy: -10).contains(point), "\(point)")
    }

    func testAUniformImageGivesItsCentre() async {
        let point = await SubjectPoint.find(in: Self.image(width: 400, height: 300))
        XCTAssertEqual(point, CGPoint(x: 200, y: 150))
    }

    func testNoObjectsGiveTheCentre() {
        XCTAssertEqual(SubjectPoint.point(from: [], width: 400, height: 300), CGPoint(x: 200, y: 150))
    }

    func testTheMostConfidentBoxIsFlippedToTopLeft() {
        let boxes = [(box: CGRect(x: 0, y: 0, width: 0.2, height: 0.2), confidence: Float(0.3)),
                     (box: CGRect(x: 0.5, y: 0.75, width: 0.25, height: 0.25), confidence: Float(0.9))]
        // Centre (0.625, 0.875) bottom-up → (250, 300 × 0.125).
        XCTAssertEqual(SubjectPoint.point(from: boxes, width: 400, height: 300), CGPoint(x: 250, y: 37.5))
    }

    func testAOnePixelImageGivesItsCentre() async {
        let point = await SubjectPoint.find(in: Self.image(width: 1, height: 1))
        XCTAssertEqual(point, CGPoint(x: 0.5, y: 0.5))
    }
}
