import XCTest
@testable import ImagenCore

/// The canvas stacks two gestures: the brush (inner) and Select's click (outer). A switched-off outer gesture must
/// leave the inner one working: with the Brush tool, painting works.
final class CanvasGesturesTests: XCTestCase {
    func testTheBrushPaintsWhenSelectIsOff() {
        let reach = CanvasGestures.reach(brushes: true, selects: false)
        XCTAssertEqual(reach.brush, .enabled)
        XCTAssertEqual(reach.click, .childrenOnly, "the switched-off click must not switch off the brush inside it")
    }

    func testSelectClicksWhenTheBrushIsOff() {
        let reach = CanvasGestures.reach(brushes: false, selects: true)
        XCTAssertEqual(reach.brush, .childrenOnly)
        XCTAssertEqual(reach.click, .enabled)
    }

    func testNeitherToolTakesNothing() {
        let reach = CanvasGestures.reach(brushes: false, selects: false)
        XCTAssertEqual(reach.brush, .childrenOnly)
        XCTAssertEqual(reach.click, .childrenOnly)
    }
}
