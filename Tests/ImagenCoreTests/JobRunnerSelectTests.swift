import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Click-to-select through the job runner: a click is planned like a job (model selection, memory guard, file check)
/// but is never a job itself.
final class JobRunnerSelectTests: XCTestCase {
    static let gib = JobRunnerTests.gib

    func testASelectRequestIsNeverAJob() async throws {
        let fixture = try makeFixture()
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture) }
        let engine = FakeEngine()
        let upscaler = FakeUpscaleEngine()
        let history = HistoryStore(file: fixture.historyFile)
        let runner = JobRunner(catalog: fixture.catalog, memory: FakeProbe(physicalMemory: 64 * Self.gib,
                                                                            available: 60 * Self.gib),
                               chosenTier: nil, store: fixture.store, engine: engine, upscaler: upscaler,
                               outputFolder: fixture.output, history: history, faceDetector: { _ in true })
        let request = JobRequest(task: .select, style: .standard, prompt: "a lamp post",
                                 source: JobRunnerTests.solid(128, 128, red: 0, green: 1, blue: 0))
        do {
            _ = try await runner.run(request) { _ in }
            XCTFail("a select request ran as a job")
        } catch {
            XCTAssertEqual(error as? JobError, .unsupportedTask(.select))
        }
        let started = await engine.started
        let upscaled = await upscaler.requests
        XCTAssertFalse(started)
        XCTAssertTrue(upscaled.isEmpty)
        let message = await MainActor.run { StudioState.message(for: JobError.unsupportedTask(.select)) }
        XCTAssertEqual(message, "That can't be run as a job.")
    }
}
