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

    private let variant = ModelVariant(id: "v", displayName: "Model", quantization: .q4, licence: "Apache-2.0",
                                       licenceURL: URL(string: "https://example.com/LICENSE")!, componentIDs: [],
                                       peaks: [], defaultSteps: 4, tasks: [.create])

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
        XCTAssertEqual(ScreenshotScene.from(environment: ["IMAGEN_SCREENSHOT_STATE": "consent"]),
                       .consent(prompt: "a lighthouse at dusk"))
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

        try await state.stage(.editMask(image: try png(), prompt: "a small wooden boat"), consentVariant: nil)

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
            try await state.stage(.editMask(image: text, prompt: "x"), consentVariant: nil)
            XCTFail("expected an error")
        } catch {}
        XCTAssertNil(state.source)
    }

    func testConsentShowsTheQuestionWithoutAJob() async throws {
        let fake = FakeJob()
        let state = try await studio(fake)

        try await state.stage(.consent(prompt: "a lighthouse at dusk"), consentVariant: variant)

        XCTAssertEqual(state.mode, .create)
        XCTAssertEqual(state.prompt, "a lighthouse at dusk")
        XCTAssertEqual(state.pendingConsent, variant)
        XCTAssertFalse(state.isRunning)
        XCTAssertEqual(fake.count, 0, "no job, no download")
        XCTAssertEqual(state.history, [], "the user's history isn't shown")

        state.answerConsent(true)
        XCTAssertNil(state.pendingConsent, "either answer closes the sheet")
        XCTAssertEqual(fake.count, 0)
    }

    func testDoneShowsTheImageInCreate() async throws {
        let state = try await studio()
        let image = try png()

        try await state.stage(.done(image: image, prompt: "a lighthouse at dusk"), consentVariant: nil)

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

        try await state.stage(.editEmpty, consentVariant: nil)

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

        try await state.stage(.styles(image: image, prompt: "a black dog", style: .darkAntihero), consentVariant: nil)

        XCTAssertEqual(state.mode, .create)
        XCTAssertEqual(state.style, .darkAntihero)
        XCTAssertEqual(state.prompt, "a black dog")
        XCTAssertEqual(state.phase, .done(image))
        XCTAssertEqual(state.history.map(\.style), [.darkAntihero])
        XCTAssertEqual(fake.count, 0)

        try await state.stage(.styles(image: nil, prompt: "a black dog", style: .standard), consentVariant: nil)
        XCTAssertEqual(state.style, .standard)
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(state.history, [])
    }
}
#endif
