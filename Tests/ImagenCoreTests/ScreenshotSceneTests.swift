#if DEBUG
import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// The debug-only launch states for the README screenshots (`IMAGEN_SCREENSHOT_STATE`).
@MainActor
final class ScreenshotSceneTests: XCTestCase {
    private var images: ImageFixtures!

    override func setUpWithError() throws {
        images = try ImageFixtures()
    }

    override func tearDown() {
        images.remove()
    }

    private func png() throws -> URL {
        try images.write(images.solid(width: 400, height: 300), as: .png, name: "bench.png")
    }

    // MARK: - Reading the environment

    func testNoVariableMeansNoScene() {
        XCTAssertNil(ScreenshotScene.from(environment: [:]))
        XCTAssertNil(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": ""]))
        XCTAssertNil(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "nonsense"]))
    }

    func testScenesWithAnImageNeedOne() {
        XCTAssertNil(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "edit-mask"]))
        XCTAssertNil(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "done"]))
    }

    func testReadsEachScene() {
        let image = "/photos/bench.png"
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "edit-mask",
                                                          "IMAGEN_SCREENSHOT_IMAGE": image]),
                       .editMask(image: URL(fileURLWithPath: image), prompt: "a small wooden boat"))
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "no-models"]),
                       .noModels(prompt: "a lighthouse at dusk"))
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "done",
                                                          "IMAGEN_SCREENSHOT_IMAGE": image,
                                                          "IMAGEN_SCREENSHOT_PROMPT": "a lighthouse"]),
                       .done(image: URL(fileURLWithPath: image), prompt: "a lighthouse"))
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "edit-empty"]), .editEmpty)
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "styles"]),
                       .styles(image: nil, prompt: "a black dog sitting on a city street at night", style: .darkAntihero))
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "styles",
                                                          "IMAGEN_SCREENSHOT_IMAGE": image]),
                       .styles(image: URL(fileURLWithPath: image), prompt: "a black dog sitting on a city street at night",
                               style: .darkAntihero))
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "styles",
                                                          "IMAGEN_SCREENSHOT_STYLE": "poster"]),
                       .styles(image: nil, prompt: "a black dog sitting on a city street at night", style: .poster))
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "styles",
                                                          "IMAGEN_SCREENSHOT_STYLE": "spiderman"]),
                       .styles(image: nil, prompt: "a black dog sitting on a city street at night", style: .darkAntihero),
                       "a style that can't be read is the scene's own")
    }

    // MARK: - Staging the studio

    /// A studio whose stored history isn't empty, as on a Mac that has made images.
    private func studio(_ fake: FakeJob? = nil) async throws -> StudioState {
        let theirs = HistoryItem(file: URL(fileURLWithPath: "/elsewhere/theirs.png"), date: Date(), task: .create,
                                 style: .art, prompt: "their image", variantID: "v", seed: 1, width: 8, height: 8)
        let state = StudioState(run: (fake ?? FakeJob()).runner, loadHistory: { [theirs] })
        await state.refreshHistory()
        XCTAssertEqual(state.history.count, 1)
        return state
    }

    func testEditMaskOpensTheImageWithStrokesAndADescription() async throws {
        let fake = FakeJob()
        let state = try await studio(fake)

        try await state.stage(.editMask(image: try png(), prompt: "a small wooden boat"))

        XCTAssertEqual(state.mode, .edit)
        XCTAssertEqual(state.editTask, .replace)
        XCTAssertEqual(state.editPrompt, "a small wooden boat")
        XCTAssertEqual(state.source?.width, 400)
        XCTAssertEqual(state.sourceName, "bench.png")
        XCTAssertFalse(state.strokes.isEmpty)
        XCTAssertFalse(state.strokes.contains(where: \.erases))
        XCTAssertEqual(state.brushRadius, state.strokes.first?.radius, "the size control shows the strokes' size")
        let points = state.strokes.flatMap(\.points)
        XCTAssertTrue(points.allSatisfy { (0...400).contains($0.x) && (0...300).contains($0.y) }, "inside the image")
        XCTAssertTrue(state.canEdit)
        XCTAssertFalse(state.isRunning)
        XCTAssertEqual(fake.count, 0, "no job starts")
        XCTAssertEqual(state.history, [], "the user's history isn't shown")
    }

    func testEditMaskOfAnUnreadableFileThrows() async throws {
        let state = StudioState(run: FakeJob().runner)
        let text = images.folder.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: text)

        do {
            try await state.stage(.editMask(image: text, prompt: "x"))
            XCTFail("expected an error")
        } catch {}
        XCTAssertNil(state.source)
    }

    func testNoModelsShowsGenerateImageWithADescriptionWithoutAJob() async throws {
        let fake = FakeJob()
        let state = try await studio(fake)

        try await state.stage(.noModels(prompt: "a lighthouse at dusk"))

        XCTAssertEqual(state.mode, .create)
        XCTAssertEqual(state.prompt, "a lighthouse at dusk")
        XCTAssertFalse(state.isRunning)
        XCTAssertEqual(fake.count, 0, "no job, no download")
        XCTAssertEqual(state.history, [], "the user's history isn't shown")
    }

    func testDoneShowsTheImageInCreate() async throws {
        let state = try await studio()
        let image = try png()

        try await state.stage(.done(image: image, prompt: "a lighthouse at dusk"))

        XCTAssertEqual(state.mode, .create)
        XCTAssertEqual(state.prompt, "a lighthouse at dusk")
        XCTAssertEqual(state.shownPrompt, "a lighthouse at dusk")
        XCTAssertEqual(state.phase, .done(image))
        XCTAssertEqual(state.history.map(\.file), [image], "only the scene's image is in the history")
        XCTAssertFalse(state.isRunning)
    }

    func testEditEmptyShowsEditWithNoImage() async throws {
        let fake = FakeJob()
        let state = try await studio(fake)

        try await state.stage(.editEmpty)

        XCTAssertEqual(state.mode, .edit)
        XCTAssertNil(state.source)
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(state.history, [])
        XCTAssertEqual(fake.count, 0)
    }

    func testStylesShowsAComicsStyle() async throws {
        let fake = FakeJob()
        let state = try await studio(fake)
        let image = try png()

        try await state.stage(.styles(image: image, prompt: "a black dog", style: .darkAntihero))

        XCTAssertEqual(state.mode, .create)
        XCTAssertEqual(state.style, .darkAntihero)
        XCTAssertEqual(state.prompt, "a black dog")
        XCTAssertEqual(state.phase, .done(image))
        XCTAssertEqual(state.history.map(\.style), [.darkAntihero])
        XCTAssertEqual(fake.count, 0)

        try await state.stage(.styles(image: nil, prompt: "a black dog", style: .standard))
        XCTAssertEqual(state.style, .standard)
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(state.history, [])
    }

    func testReadsTheReferenceAndImproveScenes() {
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "create-references",
                                                          "IMAGEN_SCREENSHOT_REFERENCES": "/a/man.png:/a/chair.png"]),
                       .references(images: [URL(fileURLWithPath: "/a/man.png"), URL(fileURLWithPath: "/a/chair.png")],
                                   prompt: "the man from image 1 sitting in the armchair from image 2", style: .standard))
        XCTAssertNil(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "create-references"]))
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "improve",
                                                          "IMAGEN_SCREENSHOT_PROMPT": "A black dog, sleek.",
                                                          "IMAGEN_SCREENSHOT_ORIGINAL": "a black dog",
                                                          "IMAGEN_SCREENSHOT_STYLE": "mangaAnime"]),
                       .improve(prompt: "A black dog, sleek.", original: "a black dog", style: .mangaAnime))
    }

    func testReferencesSceneShowsNumberedReferencesWithoutAJob() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        let first = try png()
        let second = try images.write(images.solid(width: 200, height: 300), as: .png, name: "chair.png")
        try await state.stage(.references(images: [first, second], prompt: "the man from image 1", style: .cartoon))
        XCTAssertEqual(state.mode, .create)
        XCTAssertEqual(state.references.map(\.name), ["bench.png", "chair.png"])
        XCTAssertEqual(state.prompt, "the man from image 1")
        XCTAssertEqual(state.style, .cartoon)
        XCTAssertEqual(fake.count, 0)
    }

    func testImproveSceneShowsTheImprovedPromptWithTheWayBack() async throws {
        let state = StudioState(run: FakeJob().runner, improve: { _, _, _, _ in "" })
        try await state.stage(.improve(prompt: "A black dog, sleek.", original: "a black dog", style: .mangaAnime))
        XCTAssertEqual(state.prompt, "A black dog, sleek.")
        XCTAssertTrue(state.canUndoImprove)
        XCTAssertFalse(state.isImproving)
    }

    func testReadsTheExtendScene() {
        let image = URL(fileURLWithPath: "/photos/bench.png")
        XCTAssertNil(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "extend"]), "needs an image")
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "extend",
                                                          "IMAGEN_SCREENSHOT_IMAGE": image.path]),
                       .extend(image: image, prompt: "", layout: .wider))
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "extend",
                                                          "IMAGEN_SCREENSHOT_IMAGE": image.path,
                                                          "IMAGEN_SCREENSHOT_PROMPT": "a park at dusk",
                                                          "IMAGEN_SCREENSHOT_LAYOUT": "zoomOut"]),
                       .extend(image: image, prompt: "a park at dusk", layout: .zoomOut))
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "extend",
                                                          "IMAGEN_SCREENSHOT_IMAGE": image.path,
                                                          "IMAGEN_SCREENSHOT_LAYOUT": "Wider"]),
                       .extend(image: image, prompt: "", layout: .wider), "a bad raw value falls back to the default")
    }

    func testExtendSceneShowsTheLayoutWithoutAJob() async throws {
        let fake = FakeJob()
        let state = try await studio(fake)
        try await state.stage(.extend(image: try png(), prompt: "a park", layout: .square))
        XCTAssertEqual(state.mode, .edit)
        XCTAssertEqual(state.editTask, .extend)
        XCTAssertEqual(state.extendLayout, .square)
        XCTAssertEqual(state.editPrompt, "a park")
        XCTAssertEqual(state.strokes, [])
        XCTAssertEqual(state.source?.width, 400)
        XCTAssertNotNil(state.extendPreviewSize)
        XCTAssertTrue(state.canEdit)
        XCTAssertEqual(fake.count, 0)
        XCTAssertEqual(state.history, [])
    }

    func testReadsTheUpscaleScene() {
        let image = URL(fileURLWithPath: "/photos/lighthouse.png")
        XCTAssertNil(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "upscale"]), "needs an image")
        func scene(_ factor: String?) -> ScreenshotScene? {
            var environment = ["IMAGEN_SCREENSHOT_STATE": "upscale", "IMAGEN_SCREENSHOT_IMAGE": image.path]
            environment["IMAGEN_SCREENSHOT_FACTOR"] = factor
            return ScreenshotScene.from(environment: environment)
        }
        XCTAssertEqual(scene(nil), .upscale(image: image, factor: .x2))
        XCTAssertEqual(scene("4"), .upscale(image: image, factor: .x4))
        XCTAssertEqual(scene("2"), .upscale(image: image, factor: .x2))
        XCTAssertEqual(scene("3"), .upscale(image: image, factor: .x2), "anything else is ×2")
        XCTAssertEqual(scene("x4"), .upscale(image: image, factor: .x2))
    }

    func testUpscaleSceneShowsTheFactorWithoutAJob() async throws {
        let fake = FakeJob()
        let state = try await studio(fake)
        state.editPrompt = "left over"
        try await state.stage(.upscale(image: try png(), factor: .x4))
        XCTAssertEqual(state.mode, .edit)
        XCTAssertEqual(state.editTask, .upscale)
        XCTAssertEqual(state.upscaleFactor, .x4)
        XCTAssertEqual(state.strokes, [])
        XCTAssertEqual(state.source?.width, 400)
        XCTAssertNotNil(state.upscaleNote)
        XCTAssertTrue(state.canEdit)
        XCTAssertEqual(fake.count, 0)
        XCTAssertEqual(state.history, [])
    }
}
#endif
