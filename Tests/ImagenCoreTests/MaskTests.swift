import CoreGraphics
import XCTest
@testable import ImagenCore

final class MaskTests: XCTestCase {
    func grey(_ mask: CGImage, _ col: Int, _ row: Int) -> UInt8 {
        var byte: UInt8 = 0
        let ctx = CGContext(data: &byte, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.draw(mask, in: CGRect(x: -col, y: -(mask.height - 1 - row), width: mask.width, height: mask.height))
        return byte
    }

    func testEmptyMaskThrows() {
        let size = CGSize(width: 100, height: 100)
        XCTAssertThrowsError(try Mask.render([], size: size)) { XCTAssertEqual($0 as? MaskError, .empty) }
        let erase = BrushStroke(points: [CGPoint(x: 50, y: 50)], radius: 10, erases: true)
        XCTAssertThrowsError(try Mask.render([erase], size: size)) { XCTAssertEqual($0 as? MaskError, .empty) }
    }

    func testStrokeMarksPixels() throws {
        let stroke = BrushStroke(points: [CGPoint(x: 50, y: 50)], radius: 10, erases: false)
        let mask = try Mask.render([stroke], size: CGSize(width: 100, height: 100))
        XCTAssertEqual(grey(mask, 50, 50), 255)
        XCTAssertEqual(grey(mask, 0, 0), 0)
        XCTAssertEqual(grey(mask, 99, 99), 0)
    }

    func testErasingStrokeClearsPixels() throws {
        let paint = BrushStroke(points: [CGPoint(x: 50, y: 50)], radius: 30, erases: false)
        let erase = BrushStroke(points: [CGPoint(x: 50, y: 50)], radius: 10, erases: true)
        let mask = try Mask.render([paint, erase], size: CGSize(width: 100, height: 100))
        XCTAssertEqual(grey(mask, 50, 50), 0)
        XCTAssertEqual(grey(mask, 50, 30), 255)
    }

    func testYAxisPointsDown() throws {
        let stroke = BrushStroke(points: [CGPoint(x: 10, y: 10)], radius: 4, erases: false)
        let mask = try Mask.render([stroke], size: CGSize(width: 100, height: 100))
        XCTAssertEqual(grey(mask, 10, 10), 255)
        XCTAssertEqual(grey(mask, 10, 89), 0)
    }

    func testBoundsOfStroke() throws {
        let stroke = BrushStroke(points: [CGPoint(x: 50, y: 40), CGPoint(x: 70, y: 40)], radius: 5, erases: false)
        let mask = try Mask.render([stroke], size: CGSize(width: 100, height: 100))
        let bounds = try XCTUnwrap(Mask.bounds(of: mask))
        XCTAssertEqual(bounds.minX, 45, accuracy: 1)
        XCTAssertEqual(bounds.maxX, 75, accuracy: 1)
        XCTAssertEqual(bounds.minY, 35, accuracy: 1)
        XCTAssertEqual(bounds.maxY, 45, accuracy: 1)
    }
}
