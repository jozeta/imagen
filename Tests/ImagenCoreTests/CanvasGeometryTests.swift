import CoreGraphics
import XCTest
@testable import ImagenCore

final class CanvasGeometryTests: XCTestCase {
    private func assertMaps(_ geometry: CanvasGeometry, view: CGPoint, to pixel: CGPoint,
                            file: StaticString = #filePath, line: UInt = #line) {
        guard let mapped = geometry.imagePoint(for: view) else {
            return XCTFail("\(view) should be on the image", file: file, line: line)
        }
        XCTAssertEqual(mapped.x, pixel.x, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(mapped.y, pixel.y, accuracy: 0.001, file: file, line: line)
        let back = geometry.viewPoint(for: pixel)
        XCTAssertEqual(back.x, view.x, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(back.y, view.y, accuracy: 0.001, file: file, line: line)
    }

    func testLandscapeInAWiderView() {
        // 2000 × 1000 in 1000 × 250: height limits, scale 0.25, image 500 wide centred at x 250.
        let geometry = CanvasGeometry(imageSize: CGSize(width: 2000, height: 1000), viewSize: CGSize(width: 1000, height: 250))
        XCTAssertEqual(geometry.scale, 0.25)
        XCTAssertEqual(geometry.imageFrame, CGRect(x: 250, y: 0, width: 500, height: 250))
        assertMaps(geometry, view: CGPoint(x: 250, y: 0), to: .zero)
        assertMaps(geometry, view: CGPoint(x: 750, y: 250), to: CGPoint(x: 2000, y: 1000))
        assertMaps(geometry, view: CGPoint(x: 500, y: 125), to: CGPoint(x: 1000, y: 500))
    }

    func testLandscapeInATallerView() {
        // 2000 × 1000 in 1000 × 1000: width limits, scale 0.5, image 500 high centred at y 250.
        let geometry = CanvasGeometry(imageSize: CGSize(width: 2000, height: 1000), viewSize: CGSize(width: 1000, height: 1000))
        XCTAssertEqual(geometry.scale, 0.5)
        XCTAssertEqual(geometry.imageFrame, CGRect(x: 0, y: 250, width: 1000, height: 500))
        assertMaps(geometry, view: CGPoint(x: 0, y: 250), to: .zero)
        assertMaps(geometry, view: CGPoint(x: 1000, y: 750), to: CGPoint(x: 2000, y: 1000))
        assertMaps(geometry, view: CGPoint(x: 500, y: 500), to: CGPoint(x: 1000, y: 500))
    }

    func testPortraitInAWiderView() {
        // 1000 × 2000 in 1000 × 500: scale 0.25, image 250 wide centred at x 375.
        let geometry = CanvasGeometry(imageSize: CGSize(width: 1000, height: 2000), viewSize: CGSize(width: 1000, height: 500))
        XCTAssertEqual(geometry.imageFrame, CGRect(x: 375, y: 0, width: 250, height: 500))
        assertMaps(geometry, view: CGPoint(x: 375, y: 0), to: .zero)
        assertMaps(geometry, view: CGPoint(x: 625, y: 500), to: CGPoint(x: 1000, y: 2000))
        assertMaps(geometry, view: CGPoint(x: 500, y: 250), to: CGPoint(x: 500, y: 1000))
    }

    func testPortraitInATallerView() {
        // 1000 × 2000 in 500 × 1500: scale 0.5, image 1000 high centred at y 250.
        let geometry = CanvasGeometry(imageSize: CGSize(width: 1000, height: 2000), viewSize: CGSize(width: 500, height: 1500))
        XCTAssertEqual(geometry.imageFrame, CGRect(x: 0, y: 250, width: 500, height: 1000))
        assertMaps(geometry, view: CGPoint(x: 0, y: 250), to: .zero)
        assertMaps(geometry, view: CGPoint(x: 500, y: 1250), to: CGPoint(x: 1000, y: 2000))
        assertMaps(geometry, view: CGPoint(x: 250, y: 750), to: CGPoint(x: 500, y: 1000))
    }

    func testPointsOutsideTheImageStartNothingAndAreClampedWithinAStroke() {
        let geometry = CanvasGeometry(imageSize: CGSize(width: 2000, height: 1000), viewSize: CGSize(width: 1000, height: 250))
        // In the letterbox: no stroke starts there.
        XCTAssertNil(geometry.imagePoint(for: CGPoint(x: 100, y: 100)))
        XCTAssertNil(geometry.imagePoint(for: CGPoint(x: 800, y: 100)))
        XCTAssertNil(geometry.imagePoint(for: CGPoint(x: 500, y: -1)))
        // A stroke that wanders out is held at the image's edge.
        XCTAssertEqual(geometry.clampedImagePoint(for: CGPoint(x: 100, y: 125)), CGPoint(x: 0, y: 500))
        XCTAssertEqual(geometry.clampedImagePoint(for: CGPoint(x: 900, y: 400)), CGPoint(x: 2000, y: 1000))
        XCTAssertEqual(geometry.clampedImagePoint(for: CGPoint(x: 500, y: -50)), CGPoint(x: 1000, y: 0))
    }

    func testBrushRadiusScalesToTheView() {
        let geometry = CanvasGeometry(imageSize: CGSize(width: 2000, height: 1000), viewSize: CGSize(width: 1000, height: 250))
        XCTAssertEqual(geometry.viewLength(40), 10)
    }

    func testEmptySizesDoNotDivideByZero() {
        let geometry = CanvasGeometry(imageSize: .zero, viewSize: CGSize(width: 100, height: 100))
        XCTAssertNil(geometry.imagePoint(for: CGPoint(x: 50, y: 50)))
        let noView = CanvasGeometry(imageSize: CGSize(width: 100, height: 100), viewSize: .zero)
        XCTAssertNil(noView.imagePoint(for: .zero))
    }
}
