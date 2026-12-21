import Foundation
import XCTest
@testable import ImagenCore

/// The notes a finished job leaves (an image the history missed), and checking the models folder through the studio.
@MainActor
final class StudioStateNotesTests: XCTestCase {
    private let output = URL(fileURLWithPath: "/tmp/imagen-tests/2026-12-21 14.05.00.png")

    func testImageMissedByHistoryShowsWhereItWasSaved() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.generate()
        try await waitFor { fake.started }

        fake.succeed(output, historyProblem: .notAdded)

        try await waitFor { !state.isRunning }
        XCTAssertEqual(state.phase, .done(output), "the image still shows")
        XCTAssertEqual(state.historyNote,
                       "Saved to /tmp/imagen-tests, but it couldn't be added to history.")
        state.show(HistoryItem(file: output, date: Date(), task: .create, style: .standard, prompt: "older",
                               variantID: "", seed: 0, width: 1, height: 1))
        XCTAssertNil(state.historyNote, "an image from the history has no such note")
        state.generate()
        try await waitFor { fake.count == 2 }
        fake.succeed(output, historyProblem: .notAdded)
        try await waitFor { state.historyNote != nil }
        state.generate()
        XCTAssertNil(state.historyNote, "a new job starts without it")
    }

    func testReadOnlyHistoryNoteNamesTheHistoryFile() {
        let history = URL(fileURLWithPath: "/Users/me/Library/Application Support/imagen/history.json")
        XCTAssertEqual(StudioState.historyNote(.readOnly(history), savedIn: output),
                       "Saved to /tmp/imagen-tests, but it couldn't be added to history. History can't be updated: "
                           + "/Users/me/Library/Application Support/imagen/history.json can't be read or replaced.")
        XCTAssertEqual(StudioState.historyNote(.notAdded, savedIn: output),
                       "Saved to /tmp/imagen-tests, but it couldn't be added to history.")
    }

    func testCheckingModelsShowsProgressAndCanBeCancelled() async throws {
        let state = StudioState(run: FakeJob().runner)
        let gate = Gate()
        state.check { progress in
            progress(0.5)
            await gate.wait()
            try Task.checkCancellation()
        }
        XCTAssertTrue(state.isRunning)
        try await waitFor { state.phase == .checking(0.5) }
        state.prompt = "a cat"
        XCTAssertFalse(state.canGenerate, "no job while models are checked")

        state.cancel()

        XCTAssertEqual(state.phase, .idle)
        XCTAssertFalse(state.isRunning)
        await gate.open()
    }

    func testFinishedCheckGoesBackToIdle() async throws {
        let state = StudioState(run: FakeJob().runner)
        state.check { progress in progress(1) }
        try await waitFor { !state.isRunning }
        XCTAssertEqual(state.phase, .idle)
    }

    func testCheckEventsShowAsChecking() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.generate()
        try await waitFor { fake.started }
        fake.emit(.checking(0.25))
        try await waitFor { state.phase == .checking(0.25) }
    }
}
