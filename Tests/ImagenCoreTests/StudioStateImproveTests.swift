import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// An Improve call the test drives by hand: it records what it was asked, streams what the test sends and waits for
/// `succeed` or `fail` (or a cancel).
@MainActor
final class FakeImprove {
    struct Call {
        let prompt: String
        let style: Style
        let references: Int
    }

    private(set) var calls: [Call] = []
    private var onText: (@Sendable (String) -> Bool)?
    private var finish: CheckedContinuation<String, Error>?
    private(set) var wasCancelled = false

    var started: Bool { finish != nil }

    nonisolated var improve: StudioState.Improve {
        { prompt, style, references, onText in
            try await self.run(prompt: prompt, style: style, references: references.count, onText: onText)
        }
    }

    private func run(prompt: String, style: Style, references: Int,
                     onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        calls.append(Call(prompt: prompt, style: style, references: references))
        self.onText = onText
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { finish = $0 }
        } onCancel: {
            Task { @MainActor in
                self.wasCancelled = true
                self.fail(JobError.cancelled)
            }
        }
    }

    func stream(_ text: String) {
        _ = onText?(text)
    }

    func succeed(_ text: String) {
        finish?.resume(returning: text)
        finish = nil
    }

    func fail(_ error: Error) {
        finish?.resume(throwing: error)
        finish = nil
    }
}

/// ✨ Improve prompt: streams into the description, Stop or a refusal puts the user's text back, ⌘Z after an
/// improvement does too, and the history keeps both.
@MainActor
final class StudioStateImproveTests: XCTestCase {
    private let output = URL(fileURLWithPath: "/tmp/imagen-tests/2026-12-21 14.05.00.png")

    private func make(_ fake: FakeImprove, job: FakeJob? = nil) -> StudioState {
        let state = StudioState(run: (job ?? FakeJob()).runner, improve: fake.improve)
        state.prompt = "a black dog"
        state.style = .mangaAnime
        return state
    }

    func testImproveStreamsIntoThePromptAndKeepsTheFinalText() async throws {
        let fake = FakeImprove()
        let state = make(fake)
        XCTAssertTrue(state.canImprove)

        state.improve()
        XCTAssertTrue(state.isImproving)
        XCTAssertFalse(state.canImprove, "one at a time")
        XCTAssertFalse(state.canGenerate, "no image while the prompt is being rewritten")
        state.generate()
        XCTAssertFalse(state.isRunning, "Generate does nothing while Improve runs")
        try await waitFor { fake.started }
        XCTAssertEqual(fake.calls.map(\.prompt), ["a black dog"])
        XCTAssertEqual(fake.calls.first?.style, .mangaAnime)

        fake.stream("A black dog")
        try await waitFor { state.prompt == "A black dog" }
        fake.stream("A black dog, sleek\u{FFFD}")
        try await waitFor { state.prompt == "A black dog, sleek" }
        fake.succeed("A black dog, sleek and muscular, in clean line art.")

        try await waitFor { !state.isImproving }
        XCTAssertEqual(state.prompt, "A black dog, sleek and muscular, in clean line art.")
        XCTAssertTrue(state.canUndoImprove)
        XCTAssertNil(state.improveMessage)
        XCTAssertTrue(state.canGenerate)
    }

    func testStopRestoresTheUsersText() async throws {
        let fake = FakeImprove()
        let state = make(fake)
        state.improve()
        try await waitFor { fake.started }
        fake.stream("A black dog, sleek")
        try await waitFor { state.prompt == "A black dog, sleek" }

        state.cancelImprove()

        XCTAssertEqual(state.prompt, "a black dog")
        XCTAssertFalse(state.isImproving)
        try await waitFor { fake.wasCancelled }
        fake.stream("late text")
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(state.prompt, "a black dog", "a stopped improvement's late text is ignored")
        XCTAssertFalse(state.canUndoImprove)
        XCTAssertNil(state.improveMessage)
    }

    func testUndoAfterAnImprovementRestoresTheOriginalOnce() async throws {
        let fake = FakeImprove()
        let state = make(fake)
        state.improve()
        try await waitFor { fake.started }
        fake.succeed("A black dog in clean line art.")
        try await waitFor { !state.isImproving }

        state.undoImprove()
        XCTAssertEqual(state.prompt, "a black dog")
        XCTAssertFalse(state.canUndoImprove, "one level")
        state.undoImprove()
        XCTAssertEqual(state.prompt, "a black dog")
    }

    func testTypingAfterAnImprovementLeavesUndoToTheField() async throws {
        let fake = FakeImprove()
        let state = make(fake)
        state.improve()
        try await waitFor { fake.started }
        fake.succeed("A black dog in clean line art.")
        try await waitFor { !state.isImproving }
        state.prompt = "A black dog in clean line art, at night."
        XCTAssertFalse(state.canUndoImprove, "the field's own undo takes over once the text is edited")
    }

    func testARefusalAfterStreamingRestoresTheOriginalAndSaysWhy() async throws {
        let fake = FakeImprove()
        let state = make(fake)
        state.improve()
        try await waitFor { fake.started }
        fake.stream("Something that streamed")
        try await waitFor { state.prompt == "Something that streamed" }
        fake.fail(JobError.contentRefused(.sexualContentWithPerson))

        try await waitFor { !state.isImproving }
        XCTAssertEqual(state.prompt, "a black dog", "the streamed text isn't kept")
        XCTAssertEqual(state.improveMessage, ContentLimits.Reason.sexualContentWithPerson.message)
        XCTAssertFalse(state.canUndoImprove)

        state.prompt = "a black cat"
        XCTAssertNil(state.improveMessage, "editing the text clears the message")
    }

    func testOtherFailuresSayWhy() async throws {
        let fake = FakeImprove()
        let state = make(fake)
        state.improve()
        try await waitFor { fake.started }
        fake.fail(JobError.memory(neededBytes: 8 << 30, availableBytes: 2 << 30))
        try await waitFor { !state.isImproving }
        XCTAssertEqual(state.improveMessage, StudioState.message(for: .memory(neededBytes: 8 << 30, availableBytes: 2 << 30)))
        XCTAssertEqual(state.prompt, "a black dog")
    }

    func testImproveSendsTheReferences() async throws {
        let fake = FakeImprove()
        let images = try ImageFixtures()
        defer { images.remove() }
        let state = make(fake)
        state.addReferences([try images.write(images.solid(width: 32, height: 32), as: .png, name: "a.png")])
        try await waitFor { !state.isAddingReferences }
        state.improve()
        try await waitFor { fake.started }
        XCTAssertEqual(fake.calls.first?.references, 1)
        fake.succeed("x")
    }

    func testAGenerateAfterAnImprovementKeepsTheOriginalForTheHistory() async throws {
        let fake = FakeImprove()
        let job = FakeJob()
        let state = make(fake, job: job)
        state.improve()
        try await waitFor { fake.started }
        fake.succeed("A black dog in clean line art.")
        try await waitFor { !state.isImproving }
        state.generate()
        try await waitFor { job.started }
        XCTAssertEqual(job.requests.first?.prompt, "A black dog in clean line art.")
        XCTAssertEqual(job.requests.first?.originalPrompt, "a black dog")
        job.succeed(output)
        try await waitFor { !state.isRunning }

        state.undoImprove()
        state.generate()
        try await waitFor { job.count == 2 && job.started }
        XCTAssertNil(job.requests.last?.originalPrompt, "back to the user's own text: nothing was improved")
        job.succeed(output)
    }

    func testAnEditedImprovementIsTheUsersOwnTextForTheHistory() async throws {
        let fake = FakeImprove()
        let job = FakeJob()
        let state = make(fake, job: job)
        state.improve()
        try await waitFor { fake.started }
        fake.succeed("A black dog in clean line art.")
        try await waitFor { !state.isImproving }
        state.prompt = "a red bicycle"
        XCTAssertFalse(state.canUndoImprove)
        state.prompt = "A black dog in clean line art."
        XCTAssertFalse(state.canUndoImprove, "typing the same text back doesn't bring the improvement back")
        state.generate()
        try await waitFor { job.started }
        XCTAssertNil(job.requests.first?.originalPrompt)
        job.succeed(output)
    }

    func testImproveIsOffWhileAJobRunsAndWithoutItsModel() async throws {
        let fake = FakeImprove()
        let job = FakeJob()
        let state = make(fake, job: job)
        state.generate()
        try await waitFor { job.started }
        XCTAssertFalse(state.canImprove)
        state.improve()
        XCTAssertFalse(state.isImproving)
        job.succeed(output)
        try await waitFor { !state.isRunning }

        let eightBit = try XCTUnwrap(ModelCatalog.bundled.variant(id: "flux2-klein-4b-q8"))
        state.setAvailability([.generate: .available(eightBit), .improve: .unavailable(.noModel(recommended: eightBit))])
        XCTAssertFalse(state.canImprove)
        XCTAssertEqual(StudioState.unavailableHelp(.improve),
                       "Improve prompt needs a model. Download one in Settings → Models.")
        state.prompt = "  "
        state.setAvailability([:])
        XCTAssertFalse(state.canImprove, "nothing to improve")
    }

    func testImproveStartIsCountedAsAJob() async throws {
        let fake = FakeImprove()
        let state = make(fake)
        var started = 0
        state.onJobStart = { started += 1 }
        state.improve()
        XCTAssertEqual(started, 1)
        try await waitFor { fake.started }
        fake.succeed("x")
    }

    /// The runner is re-entrant: an edit must not start while Improve streams.
    func testEditsWaitForImprove() async throws {
        let fake = FakeImprove()
        let job = FakeJob()
        let images = try ImageFixtures()
        defer { images.remove() }
        let state = make(fake, job: job)
        state.open(try images.write(images.solid(width: 300, height: 200), as: .png, name: "photo.png"))
        try await waitFor { state.source != nil }
        state.mode = .create
        state.improve()
        state.mode = .edit
        state.editTask = .instruct
        state.editPrompt = "make it night"
        XCTAssertFalse(state.canEdit)
        state.edit()
        XCTAssertEqual(job.count, 0)
        try await waitFor { fake.started }
        fake.succeed("x")
        try await waitFor { !state.isImproving }
        XCTAssertTrue(state.canEdit)
    }
}
