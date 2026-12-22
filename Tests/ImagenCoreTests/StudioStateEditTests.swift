import CoreGraphics
import Foundation
import UniformTypeIdentifiers
import XCTest
@testable import ImagenCore

@MainActor
final class StudioStateEditTests: XCTestCase {
    private var images: ImageFixtures!
    private let stroke = BrushStroke(points: [CGPoint(x: 150, y: 100)], radius: 30, erases: false)

    override func setUpWithError() throws {
        images = try ImageFixtures()
    }

    override func tearDown() {
        images.remove()
    }

    private func png(width: Int = 300, height: Int = 200, name: String = "photo.png") throws -> URL {
        try images.write(images.solid(width: width, height: height), as: .png, name: name)
    }

    private func openedState(_ fake: FakeJob? = nil) async throws -> StudioState {
        let state = StudioState(run: (fake ?? FakeJob()).runner)
        state.open(try png())
        try await waitFor { state.source != nil }
        return state
    }

    // MARK: - Opening

    func testOpenLoadsTheImageAndSwitchesToEdit() async throws {
        let state = StudioState(run: FakeJob().runner)
        XCTAssertEqual(state.mode, .create)

        state.open(try png())

        XCTAssertEqual(state.mode, .edit)
        try await waitFor { state.source != nil }
        XCTAssertEqual(state.source?.width, 300)
        XCTAssertEqual(state.source?.height, 200)
        XCTAssertEqual(state.sourceName, "photo.png")
        XCTAssertFalse(state.isOpening)
        XCTAssertEqual(state.phase, .idle)
    }

    func testOpenRejectsNonImageWithMessage() async throws {
        let state = StudioState(run: FakeJob().runner)
        let text = images.folder.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: text)

        state.open(text)

        try await waitFor { !state.isOpening }
        XCTAssertEqual(state.phase, .failed("This file isn't an image imagen can open."))
        XCTAssertNil(state.source)
        XCTAssertEqual(state.mode, .edit)
    }

    func testAFailedOpenKeepsTheCurrentImageAndMask() async throws {
        let state = try await openedState()
        state.addStroke(stroke)
        let missing = images.folder.appendingPathComponent("gone.png")

        state.open(missing)

        try await waitFor { !state.isOpening }
        XCTAssertEqual(state.phase, .failed("This image couldn't be read. It may be damaged or no longer there."))
        XCTAssertEqual(state.source?.width, 300)
        XCTAssertEqual(state.strokes, [stroke])
    }

    func testOpeningAnotherImageClearsTheMask() async throws {
        let state = try await openedState()
        state.addStroke(stroke)

        state.open(try png(width: 64, height: 48, name: "other.png"))

        try await waitFor { state.source?.width == 64 }
        XCTAssertEqual(state.strokes, [])
        XCTAssertEqual(state.sourceName, "other.png")
    }

    func testEditingAHistoryItemOpensItsFile() async throws {
        let state = StudioState(run: FakeJob().runner)
        let file = try png(width: 96, height: 64, name: "made.png")
        let item = HistoryItem(file: file, date: Date(), task: .create, style: .standard, prompt: "a fox",
                               variantID: "flux2-klein-4b-q4", seed: 1, width: 96, height: 64)

        state.edit(item)

        XCTAssertEqual(state.mode, .edit)
        try await waitFor { state.source?.width == 96 }
    }

    func testEveryImageLoadErrorHasMessage() {
        XCTAssertEqual(StudioState.message(for: ImageLoadError.notAnImage), "This file isn't an image imagen can open.")
        let tooLarge = "This image is too large. imagen opens images up to 100 megapixels and 300 MB."
        XCTAssertEqual(StudioState.message(for: ImageLoadError.tooLarge(pixels: 200_000_000, max: 100_000_000)), tooLarge)
        XCTAssertEqual(StudioState.message(for: ImageLoadError.fileTooBig(bytes: 400 << 20, max: 300 << 20)), tooLarge)
        XCTAssertEqual(StudioState.message(for: ImageLoadError.unreadable),
                       "This image couldn't be read. It may be damaged or no longer there.")
    }

    // MARK: - Brush

    func testUndoRemovesLastStroke() async throws {
        let state = try await openedState()
        let second = BrushStroke(points: [CGPoint(x: 10, y: 10), CGPoint(x: 40, y: 40)], radius: 12, erases: true)
        state.addStroke(stroke)
        state.addStroke(second)

        state.undoStroke()

        XCTAssertEqual(state.strokes, [stroke])
        state.undoStroke()
        state.undoStroke()
        XCTAssertEqual(state.strokes, [])
    }

    func testClearMaskRemovesEveryStroke() async throws {
        let state = try await openedState()
        state.addStroke(stroke)
        state.addStroke(stroke)

        state.clearMask()

        XCTAssertEqual(state.strokes, [])
    }

    func testAStrokeWithoutPointsIsIgnored() async throws {
        let state = try await openedState()
        state.addStroke(BrushStroke(points: [], radius: 20, erases: false))
        XCTAssertEqual(state.strokes, [])
    }

    func testBrushRadiusClamped() {
        let state = StudioState(run: FakeJob().runner)
        XCTAssertEqual(state.brushRadius, 40)
        state.brushRadius = 0
        XCTAssertEqual(state.brushRadius, 5)
        state.brushRadius = 500
        XCTAssertEqual(state.brushRadius, 200)
        state.brushRadius = 120
        XCTAssertEqual(state.brushRadius, 120)
    }

    func testANewStrokeClearsAnEarlierMessage() async throws {
        let state = try await openedState()
        state.editPrompt = "a boat"
        state.edit()
        XCTAssertNotEqual(state.phase, .idle)

        state.addStroke(stroke)

        XCTAssertEqual(state.phase, .idle)
    }

}

extension StudioStateEditTests {
    // MARK: - Running edits

    func testCanEdit() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.mode = .edit
        state.editPrompt = "a boat"
        XCTAssertFalse(state.canEdit, "nothing is open")

        state.open(try png())
        try await waitFor { state.source != nil }
        XCTAssertTrue(state.canEdit)
        state.editPrompt = "  "
        XCTAssertFalse(state.canEdit, "Replace needs a description")
        state.editTask = .instruct
        XCTAssertFalse(state.canEdit, "Instruct needs an instruction")
        state.editTask = .remove
        XCTAssertTrue(state.canEdit, "Remove needs no text")
        state.mode = .create
        XCTAssertFalse(state.canEdit)
        state.mode = .edit
        state.addStroke(stroke)
        state.edit()
        XCTAssertFalse(state.canEdit, "not while a job runs")
        try await waitFor { fake.started }
        fake.fail(JobError.cancelled)
    }

    func testReplaceWithoutMaskShowsMaskMessage() async throws {
        let fake = FakeJob()
        let state = try await openedState(fake)
        state.editTask = .replace
        state.editPrompt = "a boat"

        state.edit()

        XCTAssertEqual(state.phase, .failed("Brush over the part you want to change first."))
        XCTAssertFalse(state.isRunning)
        // Only erasing strokes paint nothing either.
        state.addStroke(BrushStroke(points: [CGPoint(x: 5, y: 5)], radius: 10, erases: true))
        state.edit()
        XCTAssertEqual(state.phase, .failed("Brush over the part you want to change first."))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(fake.count, 0)
    }

    func testReplaceSendsTheMaskAndTheDescription() async throws {
        let fake = FakeJob()
        let state = try await openedState(fake)
        state.style = .art
        state.editTask = .replace
        state.editPrompt = "a small wooden boat"
        state.addStroke(stroke)

        state.edit()

        XCTAssertEqual(state.phase, .generating(0))
        try await waitFor { fake.started }
        let request = try XCTUnwrap(fake.requests.first)
        XCTAssertEqual(request.task, .replace)
        XCTAssertEqual(request.style, .art)
        XCTAssertEqual(request.prompt, "a small wooden boat")
        XCTAssertEqual(request.strokes, [stroke])
        XCTAssertEqual(request.source?.width, 300)
        XCTAssertNil(request.removeTarget)
        fake.fail(JobError.cancelled)
    }

    func testOnlyErasingLayersShowTheMaskMessage() async throws {
        let fake = FakeJob()
        let state = try await openedState(fake)
        state.editTask = .remove
        let region = try MaskLayerTests.region(CGSize(width: 300, height: 200)) { _, _ in true }
        state.maskLayers = [.region(region, erases: true), .stroke(BrushStroke(points: [.zero], radius: 9, erases: true))]

        state.edit()

        XCTAssertEqual(state.phase, .failed("Brush over the part you want to change first."))
        XCTAssertFalse(fake.started)
    }

    func testReplaceSendsTheMaskLayers() async throws {
        let fake = FakeJob()
        let state = try await openedState(fake)
        state.editPrompt = "a small wooden boat"
        let region = try MaskLayerTests.region(CGSize(width: 300, height: 200)) { (100..<150).contains($0) && $1 > 10 }
        state.maskLayers = [.region(region, erases: false)]
        state.addStroke(stroke)
        XCTAssertEqual(state.strokes, [stroke], "the stroke layers")

        state.edit()

        try await waitFor { fake.started }
        let request = try XCTUnwrap(fake.requests.first)
        XCTAssertEqual(request.maskLayers, [.region(region, erases: false), .stroke(stroke)])
        fake.fail(JobError.cancelled)
    }

    func testInstructIgnoresStrokes() async throws {
        let fake = FakeJob()
        let state = try await openedState(fake)
        state.addStroke(stroke)
        state.editTask = .instruct
        state.editPrompt = "make it night"

        state.edit()

        try await waitFor { fake.started }
        let request = try XCTUnwrap(fake.requests.first)
        XCTAssertEqual(request.task, .instruct)
        XCTAssertEqual(request.strokes, [])
        XCTAssertEqual(request.prompt, "make it night")
        XCTAssertEqual(request.source?.width, 300)
        XCTAssertEqual(state.strokes, [stroke], "the mask stays for a later Replace or Remove")
        fake.fail(JobError.cancelled)
    }

    func testRemoveSendsTheTargetOnlyWhenGiven() async throws {
        let fake = FakeJob()
        let state = try await openedState(fake)
        state.addStroke(stroke)
        state.editTask = .remove
        state.editPrompt = "left over from Replace"
        state.removeTarget = "bench"

        state.edit()
        try await waitFor { fake.started }
        fake.fail(JobError.cancelled)
        try await waitFor { !state.isRunning }
        state.removeTarget = "   "
        state.edit()
        try await waitFor { fake.count == 2 && fake.started }

        XCTAssertEqual(fake.requests.map(\.task), [.remove, .remove])
        XCTAssertEqual(fake.requests.map(\.prompt), ["", ""])
        XCTAssertEqual(fake.requests.map(\.removeTarget), ["bench", nil])
        fake.fail(JobError.cancelled)
    }

    func testUseResultAsSourceClearsStrokes() async throws {
        let fake = FakeJob()
        let state = try await openedState(fake)
        state.addStroke(stroke)
        state.editPrompt = "a boat"
        state.edit()
        try await waitFor { fake.started }
        let result = try png(width: 320, height: 240, name: "result.png")
        fake.succeed(result)
        try await waitFor { state.editResult == result }
        XCTAssertEqual(state.phase, .done(result))
        XCTAssertEqual(state.strokes, [stroke], "the mask stays until the result is kept")

        state.useResultAsSource()

        try await waitFor { state.source?.width == 320 }
        XCTAssertEqual(state.strokes, [])
        XCTAssertNil(state.editResult)
        XCTAssertEqual(state.sourceName, "result.png")
        XCTAssertEqual(state.mode, .edit)
    }

    func testDiscardingTheResultGoesBackToTheSource() async throws {
        let fake = FakeJob()
        let state = try await openedState(fake)
        state.addStroke(stroke)
        state.editPrompt = "a boat"
        state.edit()
        try await waitFor { fake.started }
        let result = try png(width: 320, height: 240, name: "result.png")
        fake.succeed(result)
        try await waitFor { state.editResult == result }

        state.discardEditResult()

        XCTAssertNil(state.editResult)
        XCTAssertEqual(state.source?.width, 300)
        XCTAssertEqual(state.strokes, [stroke], "the mask stays to try again")
    }

    func testACreateJobLeavesNoEditResult() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.generate()
        try await waitFor { fake.started }
        let result = try png(name: "made.png")
        fake.succeed(result)
        try await waitFor { state.phase == .done(result) }
        XCTAssertNil(state.editResult)
    }

    // MARK: - Text

    func testRemoveNamesWhatWasRemoved() async throws {
        let fake = FakeJob()
        let state = try await openedState(fake)
        state.addStroke(stroke)
        state.editTask = .remove
        state.removeTarget = " bench "
        state.edit()
        XCTAssertEqual(state.shownPrompt, "Removed the bench")
        try await waitFor { fake.started }
        fake.fail(JobError.cancelled)
        try await waitFor { !state.isRunning }
        state.removeTarget = ""
        state.edit()
        XCTAssertEqual(state.shownPrompt, "Removed part of the image")
        try await waitFor { fake.count == 2 && fake.started }
        fake.fail(JobError.cancelled)
    }

    func testBrushStepsAreAboutATenthAndClamped() {
        let state = StudioState(run: FakeJob().runner)
        state.adjustBrush(larger: true)
        XCTAssertEqual(state.brushRadius, 45)
        state.brushRadius = 120
        state.adjustBrush(larger: false)
        XCTAssertEqual(state.brushRadius, 108)
        state.brushRadius = 7
        state.adjustBrush(larger: false)
        XCTAssertEqual(state.brushRadius, 5)
        state.brushRadius = 195
        state.adjustBrush(larger: true)
        XCTAssertEqual(state.brushRadius, 200)
    }

    func testInstructNoteSaysHowManyMegapixels() {
        XCTAssertEqual(StudioState.instructNote(side: 1024), "Edits by instruction work at about 1 megapixel.")
        XCTAssertEqual(StudioState.instructNote(side: 1536), "Edits by instruction work at about 2.4 megapixels.")
        XCTAssertEqual(StudioState.instructNote(side: 768), "Edits by instruction work at about 0.6 megapixels.")
        XCTAssertEqual(StudioState.instructNote(style: .standard, tier: .xlarge, catalog: .bundled),
                       "Edits by instruction work at about 2.4 megapixels.")
        XCTAssertEqual(StudioState.instructNote(style: .standard, tier: .medium, catalog: .bundled),
                       "Edits by instruction work at about 1 megapixel.")
        XCTAssertNil(StudioState.instructNote(style: .standard, tier: .unsupported, catalog: .bundled))
    }
}
