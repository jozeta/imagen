import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Click-to-select through the job runner: a click is planned like a job (model selection, memory guard, file check)
/// but is never a job itself, and never throws FLUX's kept model away unless the click can't fit beside it.
final class JobRunnerSelectTests: XCTestCase {
    static let gib = JobRunnerTests.gib
    static let samID = "sam2-1-tiny"
    static let fluxID = "flux2-klein-4b-bf16"
    let image = JobRunnerTests.solid(300, 200, red: 0, green: 1, blue: 0)

    final class FaceCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }

    /// What the fake segmenter returns by default.
    static func region() throws -> RegionMask {
        try MaskLayerTests.region(CGSize(width: 300, height: 200)) { (100..<150).contains($0) && $1 > 10 }
    }

    struct Setup {
        let runner: JobRunner
        let engine: FakeEngine
        let upscaler: FakeUpscaleEngine
        let segmenter: FakeSegmentEngine
        let faces: FaceCounter
    }

    func setUp(_ fixture: Fixture, engine: FakeEngine = FakeEngine(), segmenter: FakeSegmentEngine? = nil,
               upscaler: FakeUpscaleEngine = FakeUpscaleEngine(), inpainter: InpaintEngine = FakeInpaintEngine(),
               probe: MemoryProbe = FakeProbe(physicalMemory: 64 * gib, available: 60 * gib)) throws -> Setup {
        let fallback = FakeSegmentEngine(result: try Self.region())
        let segmenter = segmenter ?? fallback
        let faces = FaceCounter()
        let runner = JobRunner(catalog: fixture.catalog, memory: probe, chosenTier: nil, store: fixture.store,
                               engine: engine, upscaler: upscaler, segmenter: segmenter, inpainter: inpainter,
                               outputFolder: fixture.output, history: HistoryStore(file: fixture.historyFile),
                               faceDetector: { _ in
            faces.add()
            return true
        })
        return Setup(runner: runner, engine: engine, upscaler: upscaler, segmenter: segmenter, faces: faces)
    }

    func assertFails(_ expected: JobError, line: UInt = #line, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? JobError, expected, line: line)
        }
    }

    func testASelectRequestIsNeverAJob() async throws {
        let fixture = try makeSelectFixture()
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture) }
        try installComponent("c-sam", in: fixture)
        let setup = try setUp(fixture)
        let request = JobRequest(task: .select, style: .standard, prompt: "a lamp post", source: image)
        do {
            _ = try await setup.runner.run(request) { _ in }
            XCTFail("a select request ran as a job")
        } catch {
            XCTAssertEqual(error as? JobError, .unsupportedTask(.select))
        }
        let started = await setup.engine.started
        let upscaled = await setup.upscaler.requests
        let segmented = await setup.segmenter.calls
        XCTAssertFalse(started)
        XCTAssertTrue(upscaled.isEmpty)
        XCTAssertEqual(segmented, 0)
        let message = await MainActor.run { StudioState.message(for: JobError.unsupportedTask(.select)) }
        XCTAssertEqual(message, "That can't be run as a job.")
    }

    func testAClickRunsTheSegmenterOnSAM() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture)
        let setup = try setUp(fixture)
        let key = UUID()

        let region = try await setup.runner.select(image: image, key: key, at: CGPoint(x: 120, y: 80))
        try await setup.runner.prepareSelection(image: image, key: key)

        XCTAssertNotNil(region)
        let requests = await setup.segmenter.requests
        let prepared = await setup.segmenter.prepared
        XCTAssertEqual(region, try Self.region())
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.point, CGPoint(x: 120, y: 80))
        XCTAssertEqual(request.image.key, key)
        XCTAssertEqual(request.image.variant.id, Self.samID)
        XCTAssertEqual(request.image.modelDirectory, fixture.store.root)
        XCTAssertTrue(request.image.image === image)
        XCTAssertEqual(prepared.map(\.key), [key])
        XCTAssertEqual(prepared.first?.variant.id, Self.samID)
        XCTAssertEqual(setup.faces.count, 0, "no content limits for a click")
        let started = await setup.engine.started
        XCTAssertFalse(started)
    }

    func testNothingFoundIsNil() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture)
        let setup = try setUp(fixture, segmenter: FakeSegmentEngine(result: nil))
        let region = try await setup.runner.select(image: image, key: UUID(), at: .zero)
        XCTAssertNil(region)
    }

    func testWithoutSAMTheModelIsMissing() async throws {
        let fixture = try makeSelectFixture()
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture) }
        try installComponent("c-up", in: fixture)
        let setup = try setUp(fixture)
        await assertFails(.modelMissing) { _ = try await setup.runner.select(image: image, key: UUID(), at: .zero) }
        await assertFails(.modelMissing) { try await setup.runner.prepareSelection(image: image, key: UUID()) }
        let calls = await setup.segmenter.calls
        XCTAssertEqual(calls, 0)
    }

    func testAChangedSAMFileIsHashedBeforeTheClick() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture, unchecked: true)
        let component = try XCTUnwrap(fixture.catalog.components.first { $0.id == "c-sam" })
        XCTAssertEqual(fixture.store.uncheckedComponents(of: try XCTUnwrap(fixture.catalog.variant(id: Self.samID)),
                                                         in: fixture.catalog).map(\.id), ["c-sam"])
        let setup = try setUp(fixture)
        _ = try await setup.runner.select(image: image, key: UUID(), at: .zero)
        XCTAssertEqual(fixture.store.state(of: component), .installed, "hashed and stamped")

        let damaged = try makeSelectFixture()
        try installComponent("c-sam", in: damaged, unchecked: true, content: DownloadFixtures.bytes(96, seed: 99))
        let other = try setUp(damaged)
        await assertFails(.modelMissing) { _ = try await other.runner.select(image: image, key: UUID(), at: .zero) }
        let calls = await other.segmenter.calls
        XCTAssertEqual(calls, 0)
    }

    func testCancellingAClickIsCancelled() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture)
        let setup = try setUp(fixture, segmenter: FakeSegmentEngine(waitForCancel: true))
        let runner = setup.runner, image = image
        let task = Task { try await runner.select(image: image, key: UUID(), at: .zero) }
        for _ in 0..<200 where await setup.segmenter.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertEqual(error as? JobError, .cancelled)
        }
    }

    func testEngineErrorsMapLikeAJobs() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture)
        let failing = try setUp(fixture, segmenter: FakeSegmentEngine(failure: FakeEngineError.boom))
        await assertFails(.engine(JobRunner.message(FakeEngineError.boom))) {
            _ = try await failing.runner.select(image: image, key: UUID(), at: .zero)
        }
        let missing = try setUp(fixture, segmenter: FakeSegmentEngine(failure: FakeEngineError.modelFilesMissing))
        await assertFails(.modelMissing) { try await missing.runner.prepareSelection(image: image, key: UUID()) }
    }

    // MARK: - Memory

    /// FLUX holds its model with 8 GiB free: the click (0.5 GiB + 3 GiB headroom) fits beside it, so FLUX keeps it.
    func testAClickThatFitsLeavesFLUXLoaded() async throws {
        let fixture = try makeSelectFixture()
        try install(Self.fluxID, in: fixture)
        try installComponent("c-sam", in: fixture)
        let engine = FakeEngine(held: Self.fluxID, heldRoot: fixture.store.root)
        let setup = try setUp(fixture, engine: engine, probe: FakeProbe(physicalMemory: 64 * Self.gib,
                                                                        available: 8 * Self.gib))
        _ = try await setup.runner.select(image: image, key: UUID(), at: .zero)
        let releases = await engine.releases
        let upscalerReleases = await setup.upscaler.releases
        XCTAssertEqual(releases, 0)
        XCTAssertEqual(upscalerReleases, 0)
        let calls = await setup.segmenter.requests.count
        XCTAssertEqual(calls, 1)
    }

    /// 3.2 GiB free while FLUX holds 4 GiB: the click doesn't fit, so FLUX and the upscaler free theirs, the guard
    /// decides again with 7.2 GiB and the click runs.
    func testAClickThatDoesntFitFreesFLUXAndDecidesAgain() async throws {
        let fixture = try makeSelectFixture()
        try install(Self.fluxID, in: fixture)
        try installComponent("c-sam", in: fixture)
        let memory = ResidentMemory(physicalMemory: 64 * Self.gib, free: 72 * Self.gib / 10, resident: 4 * Self.gib)
        memory.load()
        let engine = FakeEngine(memory: memory, held: Self.fluxID, heldRoot: fixture.store.root)
        let inpainter = FakeInpaintEngine()
        let setup = try setUp(fixture, engine: engine, inpainter: inpainter, probe: memory)
        _ = try await setup.runner.select(image: image, key: UUID(), at: .zero)
        XCTAssertEqual(inpainter.released, 1, "LaMa's kept model goes too")
        let releases = await engine.releases
        let upscalerReleases = await setup.upscaler.releases
        let segmenterReleases = await setup.segmenter.releases
        XCTAssertEqual(releases, 1)
        XCTAssertEqual(upscalerReleases, 1)
        XCTAssertEqual(segmenterReleases, 0, "a click keeps its own segmenter")
        let calls = await setup.segmenter.requests.count
        XCTAssertEqual(calls, 1)
    }

    func testAClickThatCantFitEvenThenIsRefused() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture)
        let memory = ResidentMemory(physicalMemory: 64 * Self.gib, free: 3 * Self.gib, resident: Self.gib)
        memory.load()
        let engine = FakeEngine(memory: memory, held: Self.fluxID, heldRoot: fixture.store.root)
        let setup = try setUp(fixture, engine: engine, probe: memory)
        await assertFails(.memory(neededBytes: Int64(3 * Self.gib) + 512 << 20, availableBytes: Int64(3 * Self.gib))) {
            _ = try await setup.runner.select(image: image, key: UUID(), at: .zero)
        }
        let releases = await engine.releases
        XCTAssertEqual(releases, 1)
        let calls = await setup.segmenter.calls
        XCTAssertEqual(calls, 0)
    }

    /// A Replace that doesn't fit as it stands frees the segmenter's and the upscaler's kept models before the guard
    /// decides again.
    /// A Create in progress holds FLUX for a minute; a click that fits beside it doesn't wait for it to finish.
    func testAClickThatFitsDoesntWaitForAFLUXRun() async throws {
        let fixture = try makeSelectFixture()
        try install(Self.fluxID, in: fixture)
        try installComponent("c-sam", in: fixture)
        let gate = Gate()
        let engine = FakeEngine(.holdUntil(gate))
        let setup = try setUp(fixture, engine: engine)
        let job = Task {
            try await setup.runner.run(JobRequest(task: .create, style: .standard, prompt: "a boat")) { _ in }
        }
        defer { job.cancel() }
        while await !engine.started { await Task.yield() }
        let runner = setup.runner, image = image
        let click = Task { try await runner.select(image: image, key: UUID(), at: .zero) }
        var calls = 0
        for _ in 0..<300 where calls == 0 {
            try await Task.sleep(for: .milliseconds(10))
            calls = await setup.segmenter.requests.count
        }
        XCTAssertEqual(calls, 1, "the click ran while FLUX was still busy")
        await gate.open()
        _ = try await click.value
        _ = try await job.value
        let releases = await engine.releases
        XCTAssertEqual(releases, 0)
    }

    func testAJobThatDoesntFitFreesTheSegmenterAndTheUpscaler() async throws {
        let fixture = try makeSelectFixture()
        try install(Self.fluxID, in: fixture)
        let setup = try setUp(fixture, probe: FakeProbe(physicalMemory: 64 * Self.gib, available: Self.gib))
        let request = JobRequest(task: .replace, style: .standard, prompt: "a boat",
                                 source: JobRunnerTests.solid(300, 200, red: 0, green: 0, blue: 1),
                                 strokes: [BrushStroke(points: [CGPoint(x: 150, y: 100)], radius: 30, erases: false)])
        do {
            _ = try await setup.runner.run(request) { _ in }
            XCTFail("expected a memory refusal")
        } catch {
            guard case .memory = error as? JobError else { return XCTFail("\(error)") }
        }
        let segmenterReleases = await setup.segmenter.releases
        let upscalerReleases = await setup.upscaler.releases
        XCTAssertEqual(segmenterReleases, 1)
        XCTAssertEqual(upscalerReleases, 1)
    }

    func testAnUpscaleThatFitsFreesNeither() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-up", in: fixture)
        let setup = try setUp(fixture)
        let request = JobRequest(task: .upscale, style: .standard, prompt: "", source: image, upscaleFactor: .x2)
        _ = try await setup.runner.run(request) { _ in }
        let segmenterReleases = await setup.segmenter.releases
        let upscalerReleases = await setup.upscaler.releases
        XCTAssertEqual(segmenterReleases, 0)
        XCTAssertEqual(upscalerReleases, 0)
    }
}
