import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// FLUX never runs beside SAM: every job and ✨ Improve waits for the segmenter to be idle (a warm-up or click still
/// compiling, encoding or decoding, cancelled or not) before it reads free memory.
extension JobRunnerSelectTests {
    private func heldSetUp() throws -> (Setup, Gate) {
        let fixture = try makeSelectFixture()
        try install(Self.fluxID, in: fixture)
        try installComponent("c-sam", in: fixture)
        let gate = Gate(), engine = FakeEngine()
        let segmenter = FakeSegmentEngine(result: try Self.region(), gate: gate)
        return (try setUp(fixture, engine: engine, segmenter: segmenter), gate)
    }

    /// Gives a wrong start time to reach the engine.
    private func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }

    func testCreateWaitsForAWarmUpStillRunning() async throws {
        let (setup, gate) = try heldSetUp()
        let engine = setup.engine
        let runner = setup.runner, image = image
        let warmUp = Task { try await runner.prepareSelection(image: image, key: UUID()) }
        while await setup.segmenter.prepared.isEmpty { await Task.yield() }
        warmUp.cancel() // cancelled, but Core ML runs on
        let job = Task { try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a boat")) { _ in } }
        try await settle()
        let started = await engine.started
        XCTAssertFalse(started, "FLUX ran beside SAM")
        await gate.open()
        _ = try await job.value
        let ran = await engine.started
        XCTAssertTrue(ran)
    }

    func testImproveWaitsForAClickInFlight() async throws {
        let (setup, gate) = try heldSetUp()
        let engine = setup.engine
        let runner = setup.runner, image = image
        let click = Task { try await runner.select(image: image, key: UUID(), at: .zero) }
        while await setup.segmenter.requests.isEmpty { await Task.yield() }
        let improve = Task { try await runner.improve(prompt: "a dog", style: .standard) { _ in true } }
        try await settle()
        let improving = await engine.improveRequests.count
        XCTAssertEqual(improving, 0, "the text encoder ran beside SAM")
        await gate.open()
        _ = try await click.value
        _ = try await improve.value
        let improved = await engine.improveRequests.count
        XCTAssertEqual(improved, 1)
    }

    func testAClickDoesntWaitForAnotherClick() async throws {
        let (setup, gate) = try heldSetUp()
        let runner = setup.runner, image = image
        let first = Task { try await runner.select(image: image, key: UUID(), at: .zero) }
        while await setup.segmenter.requests.isEmpty { await Task.yield() }
        let second = Task { try await runner.select(image: image, key: UUID(), at: .zero) }
        try await settle()
        let calls = await setup.segmenter.requests.count
        XCTAssertEqual(calls, 2, "clicks queue in the segmenter, not in the runner")
        await gate.open()
        _ = try await first.value
        _ = try await second.value
    }
}
