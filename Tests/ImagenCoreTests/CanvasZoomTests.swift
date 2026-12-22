import CoreGraphics
import XCTest
@testable import ImagenCore

/// Zoom and pan on the canvases: the fitted image scaled about the view's centre and moved, kept covering the view where
/// it is larger than it, and the image point under a pinch staying under the fingers.
final class CanvasZoomTests: XCTestCase {
    let image = CGSize(width: 1000, height: 500)
    let view = CGSize(width: 500, height: 500)   // fitted: 500 × 250 at (0, 125), 0.5 points per pixel

    func testFitIsTheFittedFrame() {
        let geometry = CanvasGeometry(imageSize: image, viewSize: view, zoom: .fit)
        XCTAssertEqual(geometry.imageFrame, CGRect(x: 0, y: 125, width: 500, height: 250))
        XCTAssertEqual(geometry.scale, 0.5)
    }

    func testZoomScalesAboutTheCentre() {
        let geometry = CanvasGeometry(imageSize: image, viewSize: view, zoom: CanvasZoom(scale: 2))
        XCTAssertEqual(geometry.scale, 1)
        XCTAssertEqual(geometry.imageFrame, CGRect(x: -250, y: 0, width: 1000, height: 500))
        XCTAssertEqual(geometry.imagePoint(for: CGPoint(x: 250, y: 250)), CGPoint(x: 500, y: 250))
    }

    func testPinchKeepsThePointUnderTheFingers() throws {
        let anchor = CGPoint(x: 100, y: 200)
        let before = try XCTUnwrap(CanvasGeometry(imageSize: image, viewSize: view, zoom: .fit).imagePoint(for: anchor))
        let zoom = CanvasZoom.fit.zoomed(by: 3, around: anchor, imageSize: image, viewSize: view)
        let after = try XCTUnwrap(CanvasGeometry(imageSize: image, viewSize: view, zoom: zoom).imagePoint(for: anchor))
        XCTAssertEqual(zoom.scale, 3)
        XCTAssertEqual(after.x, before.x, accuracy: 0.001)
        XCTAssertEqual(after.y, before.y, accuracy: 0.001)
    }

    func testZoomStaysBetweenFitAndSixteenTimes() {
        XCTAssertEqual(CanvasZoom.fit.zoomed(by: 0.2, around: .zero, imageSize: image, viewSize: view), .fit)
        XCTAssertEqual(CanvasZoom.fit.zoomed(by: 100, around: CGPoint(x: 250, y: 250), imageSize: image,
                                             viewSize: view).scale, CanvasZoom.maximum)
    }

    func testPanStopsAtTheImageEdges() {
        let zoom = CanvasZoom(scale: 2)
        // 1000 × 500 in a 500 × 500 view: x may move ±250, y not at all (the image is exactly as tall as the view).
        let panned = zoom.panned(by: CGSize(width: 900, height: 80), imageSize: image, viewSize: view)
        XCTAssertEqual(panned.offset, CGSize(width: 250, height: 0))
        let back = panned.panned(by: CGSize(width: -2000, height: 0), imageSize: image, viewSize: view)
        XCTAssertEqual(back.offset.width, -250)
    }

    func testAFittedImageDoesNotPan() {
        XCTAssertEqual(CanvasZoom.fit.panned(by: CGSize(width: 50, height: 50), imageSize: image, viewSize: view), .fit)
    }

    func testStepsDoubleAndHalveAroundTheCentre() {
        let zoomedIn = CanvasZoom.fit.steppedIn(imageSize: image, viewSize: view)
        XCTAssertEqual(zoomedIn.scale, 2)
        XCTAssertEqual(zoomedIn.offset, .zero)
        XCTAssertEqual(zoomedIn.steppedOut(imageSize: image, viewSize: view), .fit)
        XCTAssertTrue(CanvasZoom.fit.isFit)
        XCTAssertFalse(zoomedIn.isFit)
    }

    func testPercentIsOfActualPixels() {
        // Fitted at 0.5 points per pixel: 50 %; zoomed 3× from there: 150 %.
        XCTAssertEqual(CanvasZoom.fit.percent(imageSize: image, viewSize: view), 50)
        XCTAssertEqual(CanvasZoom(scale: 3).percent(imageSize: image, viewSize: view), 150)
    }
}
