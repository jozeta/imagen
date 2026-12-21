import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// The memory guard and the model the engine keeps loaded between jobs, and the work kind Remove by name is judged by.
extension JobRunnerTests {
    func testASecondJobReleasesTheLoadedModelInsteadOfSteppingDown() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        // 60 GiB free with nothing loaded; the loaded model takes 40 GiB of it. bf16 at 2048 needs ≈ 34.3 GiB.
        let memory = ResidentMemory(physicalMemory: 64 * Self.gib, free: 60 * Self.gib, resident: 40 * Self.gib)
        let engine = FakeEngine(memory: memory)
        let first = Recorder(), second = Recorder()
        let (runner, _) = makeRunner(fixture, engine: engine, probe: memory)

        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { first.record($0) }
        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a dog")) { second.record($0) }

        let releases = await engine.releases
        XCTAssertEqual(releases, 1, "only the second job found too little free memory")
        for recorder in [first, second] {
            XCTAssertFalse(recorder.events.contains { if case .steppedDown = $0 { return true } else { return false } })
        }
        let sent = await engine.requests
        XCTAssertEqual(sent.map { [$0.width, $0.height] }, [[2048, 2048], [2048, 2048]])
    }

    func testNoReleaseWhenTheFirstDecisionLoads() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)

        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a dog")) { _ in }

        let releases = await engine.releases
        XCTAssertEqual(releases, 0)
    }

    func testStillStepsDownWhenReleasingFreesTooLittle() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let recorder = Recorder()
        // Another model is held from an earlier job, so freeing it is worth a try.
        let engine = FakeEngine(held: "flux2-klein-4b-q4")
        let probe = QueueProbe(physicalMemory: 64 * Self.gib, available: [20 * Self.gib, 24 * Self.gib])
        let (runner, _) = makeRunner(fixture, engine: engine, probe: probe)

        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { recorder.record($0) }

        // Decided again after the release, on the memory read then: 24 GiB fits bf16 at 1536 (20 GiB would fit only 1024).
        let releases = await engine.releases
        XCTAssertEqual(releases, 1)
        XCTAssertEqual(probe.reads, 2)
        XCTAssertTrue(recorder.events.contains(.steppedDown(to: "flux2-klein-4b-bf16@1536", from: "flux2-klein-4b-bf16@2048")))
        let sent = await engine.requests
        XCTAssertEqual(sent.map { [$0.width, $0.height] }, [[1536, 1536]])
    }

    func testRemoveByNameIsGuardedWithInstructPeaks() async throws {
        // Instruct needs 4 GiB more than Replace at every side. bf16 at 1536: Replace ≈ 20.6 GiB, instruct ≈ 24.6 GiB.
        let fixture = try makeFixture(instructExtra: Int64(4) << 30)
        try install("flux2-klein-4b-bf16", in: fixture)
        let source = Self.solid(3000, 2000, red: 0, green: 1, blue: 0)
        let probe = FakeProbe(physicalMemory: 64 * Self.gib, available: 22 * Self.gib)

        let plain = Recorder()
        let (plainRunner, _) = makeRunner(fixture, probe: probe)
        _ = try await plainRunner.run(JobRequest(task: .remove, style: .standard, prompt: "", source: source,
                                                 strokes: [centreStroke])) { plain.record($0) }
        XCTAssertFalse(plain.events.contains { if case .steppedDown = $0 { return true } else { return false } })

        let named = Recorder()
        let (namedRunner, _) = makeRunner(fixture, probe: probe)
        _ = try await namedRunner.run(JobRequest(task: .remove, style: .standard, prompt: "", source: source,
                                                 strokes: [centreStroke], removeTarget: "bench")) { named.record($0) }
        XCTAssertTrue(named.events.contains(.steppedDown(to: "flux2-klein-4b-bf16@1024", from: "flux2-klein-4b-bf16@1536")))
    }

    func testRemoveByNameRefusesWhenOnlyAReplaceWouldFit() async throws {
        // A huge instruct extra: nothing measured for instruct fits, though every Replace size would.
        let fixture = try makeFixture(instructExtra: Int64(100) << 30)
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     probe: FakeProbe(physicalMemory: 64 * Self.gib, available: 22 * Self.gib))
        let request = JobRequest(task: .remove, style: .standard, prompt: "", source: Self.solid(3000, 2000, red: 0, green: 1, blue: 0),
                                 strokes: [centreStroke], removeTarget: "bench")
        do {
            _ = try await runner.run(request) { _ in }
            XCTFail("expected a memory refusal")
        } catch let JobError.memory(needed, _) {
            XCTAssertGreaterThan(needed, Int64(100) << 30)
        }
        let started = await engine.started
        XCTAssertFalse(started)
    }

    func testExtendIsGuardedWithExtendPeaks() async throws {
        // Extend needs 20 GiB more than Replace at every side. bf16: extend at 1536 ≈ 40.6 GiB, at 1024 ≈ 30.8 GiB,
        // + 3 GiB headroom; Replace at 1536 ≈ 20.6 GiB would fit in the 36 GiB free.
        let fixture = try makeFixture(extendExtra: Int64(20) << 30)
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let recorder = Recorder()
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     probe: FakeProbe(physicalMemory: 64 * Self.gib, available: 36 * Self.gib))
        _ = try await runner.run(JobRequest(task: .extend, style: .standard, prompt: "",
                                            source: Self.solid(2000, 1500, red: 0, green: 1, blue: 0),
                                            layout: .wider)) { recorder.record($0) }
        XCTAssertTrue(recorder.events.contains(.steppedDown(to: "flux2-klein-4b-bf16@1024", from: "flux2-klein-4b-bf16@1536")))
        let sent = await engine.requests
        XCTAssertEqual(sent.count, 1)
        XCTAssertLessThanOrEqual(max(sent[0].width, sent[0].height), 1024)
    }

    func testExtendRefusesWhenNoExtendSizeFits() async throws {
        let fixture = try makeFixture(extendExtra: Int64(100) << 30)
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     probe: FakeProbe(physicalMemory: 64 * Self.gib, available: 36 * Self.gib))
        do {
            _ = try await runner.run(JobRequest(task: .extend, style: .standard, prompt: "",
                                                source: Self.solid(2000, 1500, red: 0, green: 1, blue: 0),
                                                layout: .zoomOut)) { _ in }
            XCTFail("expected a memory refusal")
        } catch let JobError.memory(needed, _) {
            XCTAssertGreaterThan(needed, Int64(100) << 30)
        }
        let started = await engine.started
        XCTAssertFalse(started)
    }
}
