#if DEBUG
import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// The `select` screenshot state: its clicks, read from `IMAGEN_SCREENSHOT_POINTS`, run through the segmenter in order.
extension ScreenshotSceneTests {
    // MARK: - Click to select

    func testReadsTheSelectScene() {
        let image = URL(fileURLWithPath: "/photos/lighthouse.png")
        XCTAssertNil(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "select"]), "needs an image")
        func scene(_ points: String?) -> ScreenshotScene? {
            var environment = ["IMAGEN_SCREENSHOT_STATE": "select", "IMAGEN_SCREENSHOT_IMAGE": image.path]
            environment["IMAGEN_SCREENSHOT_POINTS"] = points
            return ScreenshotScene.from(environment: environment)
        }
        let centre = [ScreenshotClick(across: 0.5, down: 0.5, mode: .replace)]
        XCTAssertEqual(scene(nil), .select(image: image, points: centre))
        XCTAssertEqual(scene(""), .select(image: image, points: centre))
        XCTAssertEqual(scene("0.52,0.40;+0.2,0.8;-0.5,0.5"), .select(image: image, points: [
            ScreenshotClick(across: 0.52, down: 0.40, mode: .replace), ScreenshotClick(across: 0.2, down: 0.8, mode: .add),
            ScreenshotClick(across: 0.5, down: 0.5, mode: .subtract),
        ]))
        XCTAssertEqual(scene(" 0.1 , 0.2 ; + 1.5,-3 "), .select(image: image, points: [
            ScreenshotClick(across: 0.1, down: 0.2, mode: .replace), ScreenshotClick(across: 1, down: 0, mode: .add),
        ]), "spaces allowed, values held to 0…1")
        XCTAssertEqual(scene("a,b;0.3;0.3,0.4,0.5;*0.1,0.1;0.6,0.7"), .select(image: image, points: [
            ScreenshotClick(across: 0.6, down: 0.7, mode: .replace),
        ]), "malformed entries skipped")
        XCTAssertEqual(scene("nonsense"), .select(image: image, points: centre), "none left: the centre")
    }

    func testSelectSceneClicksInOrderWithoutAJob() async throws {
        let fake = FakeJob()
        let select = FakeSelect()
        select.fallback = try StudioStateSelectTests.region()
        let state = StudioState(run: fake.runner, select: select.select)
        var reported: [MaskTool] = []
        state.onMaskToolChange = { reported.append($0) }
        try await state.stage(.select(image: try png(), points: [ScreenshotClick(across: 0.25, down: 0.5, mode: .replace),
                                                                 ScreenshotClick(across: 1, down: 0, mode: .add)]))
        XCTAssertEqual(state.mode, .edit)
        XCTAssertEqual(state.editTask, .replace)
        XCTAssertEqual(state.maskTool, .select)
        XCTAssertEqual(reported, [], "a screenshot doesn't change the saved tool")
        XCTAssertEqual(select.clicks.map(\.point), [CGPoint(x: 100, y: 150), CGPoint(x: 399, y: 0)])
        XCTAssertEqual(state.maskLayers.count, 2)
        XCTAssertFalse(state.isSelecting)
        XCTAssertEqual(fake.count, 0)
        XCTAssertEqual(state.history, [])
    }
}
#endif
