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

    // MARK: - Free nothing after a cancel

    /// A click that doesn't fit waits for FLUX's answer (a Create in progress fills memory); cancelled meanwhile, it
    /// frees nothing once FLUX answers.
    func testACancelledClickWaitingForFLUXFreesNothing() async throws {
        let fixture = try makeSelectFixture()
        try install(Self.fluxID, in: fixture)
        try installComponent("c-sam", in: fixture)
        let gate = Gate()
        let memory = ResidentMemory(physicalMemory: 64 * Self.gib, free: 60 * Self.gib, resident: 59 * Self.gib)
        let engine = FakeEngine(.holdUntil(gate), memory: memory)
        let setup = try setUp(fixture, engine: engine, probe: memory)
        let runner = setup.runner, image = image
        let job = Task { try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a boat")) { _ in } }
        while await !engine.started { await Task.yield() }
        let warmUp = Task { try await runner.prepareSelection(image: image, key: UUID()) }
        try await settle() // now waiting in heldModel()
        warmUp.cancel()
        await gate.open()
        _ = try await job.value
        do {
            try await warmUp.value
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertEqual(error as? JobError, .cancelled)
        }
        let releases = await (engine.releases, setup.upscaler.releases)
        XCTAssertEqual(releases.0, 0, "FLUX's model was freed for a cancelled warm-up")
        XCTAssertEqual(releases.1, 0, "the upscaler's model was freed for a cancelled warm-up")
        let prepared = await setup.segmenter.prepared.count
        XCTAssertEqual(prepared, 0)
    }

    /// A Create that doesn't fit, waiting for SAM, is cancelled: once SAM returns it frees nothing and ends cancelled.
    func testACancelledJobWaitingForSAMFreesNothing() async throws {
        let fixture = try makeSelectFixture()
        try install(Self.fluxID, in: fixture)
        try installComponent("c-sam", in: fixture)
        let gate = Gate(), engine = FakeEngine(held: Self.fluxID)
        let segmenter = FakeSegmentEngine(result: try Self.region(), gate: gate)
        let setup = try setUp(fixture, engine: engine, segmenter: segmenter,
                              probe: FakeProbe(physicalMemory: 64 * Self.gib, available: 4 * Self.gib))
        let runner = setup.runner, image = image
        let warmUp = Task { try await runner.prepareSelection(image: image, key: UUID()) }
        while await setup.segmenter.prepared.isEmpty { await Task.yield() }
        let job = Task { try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a boat")) { _ in } }
        try await settle() // now waiting in waitUntilIdle()
        job.cancel()
        await gate.open()
        try await warmUp.value
        do {
            _ = try await job.value
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertEqual(error as? JobError, .cancelled)
        }
        let releases = await [engine.releases, setup.upscaler.releases, setup.segmenter.releases]
        XCTAssertEqual(releases, [0, 0, 0])
    }

    /// A Create that doesn't fit frees FLUX's kept model, then the upscaler's; Stop pressed while the upscaler frees its
    /// model ends the job there: the segmenter keeps its model (the next click needs no reload).
    func testAJobCancelledWhileFreeingMemoryFreesNoMore() async throws {
        let fixture = try makeSelectFixture()
        try install(Self.fluxID, in: fixture)
        try installComponent("c-sam", in: fixture)
        let gate = Gate(), engine = FakeEngine(held: Self.fluxID)
        let upscaler = FakeUpscaleEngine(releaseGate: gate)
        let setup = try setUp(fixture, engine: engine, upscaler: upscaler,
                              probe: FakeProbe(physicalMemory: 64 * Self.gib, available: 4 * Self.gib))
        let runner = setup.runner
        let job = Task { try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a boat")) { _ in } }
        while await !upscaler.releasing { await Task.yield() }
        job.cancel()
        await gate.open()
        do {
            _ = try await job.value
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertEqual(error as? JobError, .cancelled)
        }
        let releases = await [engine.releases, upscaler.releases, setup.segmenter.releases]
        XCTAssertEqual(releases, [1, 1, 0], "the segmenter's model was freed after Stop")
        let started = await engine.started
        XCTAssertFalse(started)
    }

    /// A click that doesn't fit frees FLUX's kept model and the upscaler's; cancelled meanwhile, it ends cancelled
    /// without asking SAM.
    func testAClickCancelledWhileFreeingMemoryEndsThere() async throws {
        let fixture = try makeSelectFixture()
        try install(Self.fluxID, in: fixture)
        try installComponent("c-sam", in: fixture)
        let gate = Gate(), engine = FakeEngine(held: Self.fluxID)
        let upscaler = FakeUpscaleEngine(releaseGate: gate)
        let setup = try setUp(fixture, engine: engine, upscaler: upscaler,
                              probe: FakeProbe(physicalMemory: 64 * Self.gib, available: 256 << 20))
        let runner = setup.runner, image = image
        let click = Task { try await runner.select(image: image, key: UUID(), at: .zero) }
        while await !upscaler.releasing { await Task.yield() }
        click.cancel()
        await gate.open()
        do {
            _ = try await click.value
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertEqual(error as? JobError, .cancelled)
        }
        let calls = await setup.segmenter.calls
        XCTAssertEqual(calls, 0, "SAM ran for a cancelled click")
    }
}
