import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// When a job frees the model the engine keeps from the previous job: when the decision doesn't reuse it (another
/// variant or models folder: it would be unloaded before the load anyway), or when the guard would make a better plan
/// with its memory given back. Releasing a model the job reuses for nothing costs a reload.
extension JobRunnerTests {
    static let nineB = "flux2-klein-9b-q8", fourB = "flux2-klein-4b-bf16"

    /// The fixture's 4B bf16, and a 9B (listed from Large) at twice its peaks: at 1536 about 38.1 GiB with the guard's
    /// headroom, against 20.6 GiB for the 4B.
    func nineBFixture() throws -> Fixture {
        let base = try makeFixture()
        let four = try XCTUnwrap(base.catalog.variant(id: Self.fourB))
        var nine = four
        nine.id = Self.nineB
        nine.componentIDs = ["c-flux2-klein-4b-q8"]
        nine.peaks = four.peaks.map { PeakMemory(kind: $0.kind, side: $0.side, bytes: $0.bytes * 2) }
        let catalog = try ModelCatalog(components: base.catalog.components, variants: [four, nine])
        let fixture = Fixture(catalog: catalog, contents: base.contents, store: base.store, output: base.output,
                              historyFile: base.historyFile)
        try install(Self.fourB, in: fixture)
        try install("flux2-klein-4b-q8", in: fixture)
        return fixture
    }

    /// A Large Mac with `free` GiB when nothing is loaded and an engine holding `held` that takes `resident` GiB.
    func heldRunner(_ fixture: Fixture, free: UInt64, held: String, resident: UInt64)
        -> (TestRunner, FakeEngine) {
        let memory = ResidentMemory(physicalMemory: 48 * Self.gib, free: free * Self.gib, resident: resident * Self.gib)
        memory.load()
        let engine = FakeEngine(memory: memory, held: held, heldRoot: fixture.store.root)
        let (runner, _) = makeRunner(fixture, engine: engine, probe: memory)
        return (runner, engine)
    }

    func create(_ runner: TestRunner, recorder: Recorder = Recorder()) async throws {
        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a lighthouse")) { recorder.record($0) }
    }

    /// 25 GiB free beside the held 4B, 30 with it freed: 9B (38.1) can't fit either way, the 4B at 1536 fits now.
    func testAHeld4BStaysWhen9BCanNeverFit() async throws {
        let (runner, engine) = heldRunner(try nineBFixture(), free: 30, held: Self.fourB, resident: 5)

        try await create(runner)

        let releases = await engine.releases
        XCTAssertEqual(releases, 0, "no release, so no reload of the same 4B")
        let sent = await engine.requests
        XCTAssertEqual(sent.map { "\($0.variant.id)@\($0.width)" }, ["\(Self.fourB)@1536"])
    }

    func testAHeld9BThatFitsStays() async throws {
        let (runner, engine) = heldRunner(try nineBFixture(), free: 60, held: Self.nineB, resident: 20)

        try await create(runner)

        let releases = await engine.releases
        XCTAssertEqual(releases, 0)
        let sent = await engine.requests
        XCTAssertEqual(sent.map { "\($0.variant.id)@\($0.width)" }, ["\(Self.nineB)@1536"])
    }

    /// 30 GiB free beside the held 4B (the 4B would fit), 45 with it freed (9B fits): release, then 9B at full size.
    func testAHeld4BIsReleasedWhenThatLets9BFit() async throws {
        let recorder = Recorder()
        let (runner, engine) = heldRunner(try nineBFixture(), free: 45, held: Self.fourB, resident: 15)

        try await create(runner, recorder: recorder)

        let releases = await engine.releases
        XCTAssertEqual(releases, 1)
        let sent = await engine.requests
        XCTAssertEqual(sent.map { "\($0.variant.id)@\($0.width)" }, ["\(Self.nineB)@1536"])
        XCTAssertFalse(recorder.events.contains { if case .steppedDown = $0 { return true } else { return false } })
    }

    /// The preferred model has no peak at the tier's size (its own limit): a different held model is still freed before
    /// it loads at its largest measured size; the same model held stays.
    func testTheLargestMeasuredSizeReleasesOnlyAnotherHeldModel() async throws {
        let base = try makeFixture()
        var variants = base.catalog.variants
        let index = try XCTUnwrap(variants.firstIndex { $0.id == Self.fourB })
        variants[index].peaks.removeAll { $0.kind == .create && $0.side == 2048 }
        let fixture = Fixture(catalog: try ModelCatalog(components: base.catalog.components, variants: variants),
                              contents: base.contents, store: base.store, output: base.output,
                              historyFile: base.historyFile)
        try install(Self.fourB, in: fixture)
        for (held, expected) in [("flux2-klein-4b-q4", 1), (Self.fourB, 0)] {
            let recorder = Recorder()
            let memory = ResidentMemory(physicalMemory: 64 * Self.gib, free: 60 * Self.gib, resident: 10 * Self.gib)
            memory.load()
            let engine = FakeEngine(memory: memory, held: held, heldRoot: fixture.store.root)
            let (runner, _) = makeRunner(fixture, engine: engine, probe: memory)

            try await create(runner, recorder: recorder)

            let releases = await engine.releases
            XCTAssertEqual(releases, expected, held)
            XCTAssertTrue(recorder.events.contains(.largestSize(side: 1536)), held)
            let sent = await engine.requests
            XCTAssertEqual(sent.map(\.width), [1536], held)
        }
    }

    /// 15 GiB free beside the held 4B (4B only at 1024), 30 with it freed (4B at 1536, 9B still never fits): the held
    /// 4B is the one the job would load, but freeing it gets the larger size, so it is released.
    func testAHeld4BIsReleasedWhenThatGetsItsFullSize() async throws {
        let recorder = Recorder()
        let (runner, engine) = heldRunner(try nineBFixture(), free: 30, held: Self.fourB, resident: 15)

        try await create(runner, recorder: recorder)

        let releases = await engine.releases
        XCTAssertEqual(releases, 1)
        let sent = await engine.requests
        XCTAssertEqual(sent.map { "\($0.variant.id)@\($0.width)" }, ["\(Self.fourB)@1536"])
    }

    /// The same variant held from another models folder is not the model the job loads: it is released, and the job
    /// runs at the full size. From the job's own folder it is reused.
    func testAModelHeldFromAnotherModelsFolderIsNotReused() async throws {
        let fixture = try makeFixture()
        try install(Self.fourB, in: fixture)
        let elsewhere = fixture.store.root.deletingLastPathComponent().appendingPathComponent("other-models")
        for (root, expected) in [(elsewhere, 1), (fixture.store.root, 0)] {
            let memory = ResidentMemory(physicalMemory: 48 * Self.gib, free: 40 * Self.gib, resident: 5 * Self.gib)
            memory.load()
            let engine = FakeEngine(memory: memory, held: Self.fourB, heldRoot: root)
            let (runner, _) = makeRunner(fixture, engine: engine, probe: memory)

            try await create(runner)

            let releases = await engine.releases
            XCTAssertEqual(releases, expected, root.lastPathComponent)
            let sent = await engine.requests
            XCTAssertEqual(sent.map(\.width), [1536], root.lastPathComponent)
        }
    }

    /// The previous job was cancelled and is still unloading when this one starts: memory reads low (10 GiB) until the
    /// unload finishes (40 GiB). The job decides after the engine is idle, so it runs at the full size.
    func testAJobDecidesOnTheMemoryFreedByACancelledRunsUnload() async throws {
        let fixture = try makeFixture()
        try install(Self.fourB, in: fixture)
        let recorder = Recorder()
        let memory = ResidentMemory(physicalMemory: 48 * Self.gib, free: 40 * Self.gib, resident: 30 * Self.gib)
        let engine = FakeEngine(memory: memory)
        await engine.beginUnloading()
        let (runner, _) = makeRunner(fixture, engine: engine, probe: memory)

        try await create(runner, recorder: recorder)

        let sent = await engine.requests
        XCTAssertEqual(sent.map { "\($0.variant.id)@\($0.width)" }, ["\(Self.fourB)@1536"])
        XCTAssertFalse(recorder.events.contains { if case .steppedDown = $0 { return true } else { return false } })
        let releases = await engine.releases
        XCTAssertEqual(releases, 0, "nothing left to release")
    }

    /// Improve is judged against the work Generate Image will run: with references, reference work at 1024 on Large
    /// (9B ≈ 18.6 GiB with headroom) instead of a 1536 image (≈ 38.2 GiB). In 30 GiB free, 9B rewrites the prompt only
    /// when references come with it.
    func testImproveWithReferencesFollowsGenerateWithReferences() async throws {
        let fixture = try nineBFixture()
        let twoReferences = Array(repeating: Self.solid(64, 64, red: 0, green: 0, blue: 1), count: 2)
        for (references, expected) in [([CGImage](), Self.fourB), (twoReferences, Self.nineB)] {
            let memory = ResidentMemory(physicalMemory: 48 * Self.gib, free: 30 * Self.gib, resident: 0)
            let engine = FakeEngine(memory: memory)
            let (runner, _) = makeRunner(fixture, engine: engine, probe: memory)

            _ = try await runner.runner.improve(prompt: "a black dog", style: .standard, references: references) { _ in true }

            let sent = await engine.improveRequests
            XCTAssertEqual(sent.map(\.variant.id), [expected], "\(references.count) references")
        }
    }

    /// Nothing held: nothing to free, whatever the decision.
    func testNothingHeldMeansNoRelease() async throws {
        let memory = ResidentMemory(physicalMemory: 48 * Self.gib, free: 30 * Self.gib, resident: 0)
        let engine = FakeEngine(memory: memory)
        let (runner, _) = makeRunner(try nineBFixture(), engine: engine, probe: memory)

        try await create(runner)

        let releases = await engine.releases
        XCTAssertEqual(releases, 0)
    }
}
