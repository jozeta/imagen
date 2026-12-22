import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// The studio's one zoom, for whichever canvas shows an image: ⌘+ / ⌘− / ⌘0 act on the canvas laid out last, and a
/// different image starts fitted.
@MainActor
final class StudioStateZoomTests: XCTestCase {
    let image = CGSize(width: 1000, height: 500)
    let view = CGSize(width: 500, height: 500)
    let canvas = UUID()

    func testStepsNeedALaidOutCanvas() {
        let state = StudioState(run: FakeJob().runner)
        XCTAssertFalse(state.canZoom)
        state.zoomIn()
        XCTAssertEqual(state.zoom, .fit)

        state.canvasLaidOut(imageSize: image, viewSize: view, image: "photo", canvas: canvas)
        XCTAssertTrue(state.canZoom)
        state.zoomIn()
        XCTAssertEqual(state.zoom.scale, 2)
        state.zoomOut()
        XCTAssertEqual(state.zoom, .fit)
        state.zoomIn()
        state.zoomToFit()
        XCTAssertEqual(state.zoom, .fit)
    }

    func testAnotherImageStartsFitted() {
        let state = StudioState(run: FakeJob().runner)
        state.canvasLaidOut(imageSize: image, viewSize: view, image: "photo", canvas: canvas)
        state.zoomIn()
        state.canvasLaidOut(imageSize: image, viewSize: CGSize(width: 600, height: 500), image: "photo", canvas: canvas)
        XCTAssertEqual(state.zoom.scale, 2, "a resized window keeps the zoom")
        state.canvasLaidOut(imageSize: CGSize(width: 800, height: 800), viewSize: view, image: "photo", canvas: canvas)
        XCTAssertEqual(state.zoom, .fit)
    }

    func testPinchAndPanGoThroughTheCanvas() {
        let state = StudioState(run: FakeJob().runner)
        state.canvasLaidOut(imageSize: image, viewSize: view, image: "photo", canvas: canvas)
        state.pinch(by: 4, around: CGPoint(x: 250, y: 250))
        XCTAssertEqual(state.zoom.scale, 4)
        state.pan(by: CGSize(width: 10_000, height: 0))
        XCTAssertEqual(state.zoom.offset.width, 750)
        XCTAssertEqual(state.zoomPercent, 200)
    }

    func testCanvasGoneStopsZooming() {
        let state = StudioState(run: FakeJob().runner)
        state.canvasLaidOut(imageSize: image, viewSize: view, image: "photo", canvas: canvas)
        state.zoomIn()
        state.canvasGone(canvas)
        XCTAssertFalse(state.canZoom)
        XCTAssertEqual(state.zoom, .fit)
    }

    func testAnotherImageOfTheSameSizeStartsFitted() {
        let state = StudioState(run: FakeJob().runner)
        state.canvasLaidOut(imageSize: image, viewSize: view, image: "first", canvas: canvas)
        state.zoomIn()
        state.canvasLaidOut(imageSize: image, viewSize: view, image: "second", canvas: canvas)
        XCTAssertEqual(state.zoom, .fit)
    }

    /// One canvas replacing another: the old one leaving after the new one laid out must not stop zooming.
    func testAnOldCanvasLeavingLateKeepsTheNewOne() {
        let state = StudioState(run: FakeJob().runner)
        let old = UUID(), new = UUID()
        state.canvasLaidOut(imageSize: image, viewSize: view, image: "photo", canvas: old)
        state.canvasLaidOut(imageSize: image, viewSize: view, image: "result", canvas: new)
        state.canvasGone(old)
        XCTAssertTrue(state.canZoom)
        state.canvasGone(new)
        XCTAssertFalse(state.canZoom)
    }
}
