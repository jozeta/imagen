import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import ImagenCore

/// Upscale through the job runner: it runs on the upscaler engine alone, saves what that returns, and checks size,
/// model and memory before anything loads.
final class JobRunnerUpscaleTests: XCTestCase {
    static let gib = JobRunnerTests.gib
    static let upscalerID = "realesrgan-x4plus"

    /// The FLUX fixture plus an upscaler variant (peak `upscalePeak` at side 0) with its own component.
    func makeUpscaleFixture(upscalePeak: Int64 = 1_000_000) throws -> Fixture {
        let flux = try makeFixture()
        let data = DownloadFixtures.bytes(80, seed: 9)
        var component = DownloadFixtures.component("c-up", installPath: "upscalers/up",
                                                   files: [DownloadFixtures.file("up.bin", content: data)])
        component.role = .upscaler
        let variant = ModelVariant(id: Self.upscalerID, displayName: "Real-ESRGAN x4plus", quantization: .fp16,
                                   licence: "BSD-3-Clause", licenceURL: URL(string: "https://example.com/LICENSE")!,
                                   componentIDs: ["c-up"],
                                   peaks: [PeakMemory(kind: .upscale, side: 0, bytes: upscalePeak)], defaultSteps: 1,
                                   tasks: [.upscale], engine: .coreMLUpscaler)
        var contents = flux.contents
        contents["up.bin"] = data
        return Fixture(catalog: try ModelCatalog(components: flux.catalog.components + [component],
                                                 variants: flux.catalog.variants + [variant]),
                       contents: contents, store: flux.store, output: flux.output, historyFile: flux.historyFile)
    }

    func installUpscaler(in fixture: Fixture, unchecked: Bool = false) throws {
        let component = try XCTUnwrap(fixture.catalog.components.first { $0.id == "c-up" })
        try DownloadFixtures.install(component, contents: [fixture.contents["up.bin"]!], in: fixture.store,
                                     marker: unchecked ? component.revision : nil)
    }

    func makeRunner(_ fixture: Fixture, engine: FakeEngine = FakeEngine(), upscaler: FakeUpscaleEngine = FakeUpscaleEngine(),
                    probe: MemoryProbe = FakeProbe(physicalMemory: 64 * gib, available: 60 * gib),
                    faces: Bool = false, provenanceKeys: ProvenanceKeyStore? = nil) -> (JobRunner, HistoryStore) {
        let history = HistoryStore(file: fixture.historyFile)
        let runner = JobRunner(catalog: fixture.catalog, memory: probe, chosenTier: nil, store: fixture.store,
                               engine: engine, upscaler: upscaler, segmenter: FakeSegmentEngine(),
                               outputFolder: fixture.output, history: history,
                               faceDetector: { _ in faces }, provenanceKeys: provenanceKeys)
        return (runner, history)
    }

    func upscale(_ width: Int = 300, _ height: Int = 200, factor: UpscaleFactor = .x2) -> JobRequest {
        JobRequest(task: .upscale, style: .watercolour, prompt: "", source: JobRunnerTests.solid(width, height, red: 0,
                                                                                                    green: 0, blue: 1),
                   upscaleFactor: factor)
    }

    func assertFails(_ expected: JobError, _ runner: JobRunner, _ request: JobRequest,
                     line: UInt = #line) async {
        do {
            _ = try await runner.run(request) { _ in }
            XCTFail("expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? JobError, expected, line: line)
        }
    }

    func testUpscaleSavesTheUpscalersImageWithoutTheFluxEngine() async throws {
        let fixture = try makeUpscaleFixture()
        try installUpscaler(in: fixture)
        let engine = FakeEngine(), upscaler = FakeUpscaleEngine()
        let (runner, history) = makeRunner(fixture, engine: engine, upscaler: upscaler)
        let recorder = Recorder()

        let result = try await runner.run(upscale()) { recorder.record($0) }

        let sent = await upscaler.requests
        XCTAssertEqual(sent.map(\.factor), [.x2])
        XCTAssertEqual(sent.first?.variant.id, Self.upscalerID)
        XCTAssertEqual(sent.first?.modelDirectory, fixture.store.root)
        XCTAssertEqual(sent.first.map { [$0.image.width, $0.image.height] }, [300, 200])
        let fluxRequests = await engine.requests
        XCTAssertTrue(fluxRequests.isEmpty, "the FLUX engine is never called")
        let fluxReleases = await engine.releases
        XCTAssertEqual(fluxReleases, 0)

        let saved = try ImageLoader.load(result.file)
        XCTAssertEqual([saved.width, saved.height], [600, 400])
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(result.file as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let png = try XCTUnwrap(properties?[kCGImagePropertyPNGDictionary] as? [CFString: Any])
        let title = try XCTUnwrap(png[kCGImagePropertyPNGTitle] as? String)
        XCTAssertEqual(title.split(separator: "\n").map(String.init),
                       ["factor=2", "size=600x400", "task=upscale", "variant=\(Self.upscalerID)"])

        let items = await history.all()
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.task, .upscale)
        XCTAssertEqual(item.upscaleFactor, .x2)
        XCTAssertEqual(item.prompt, "")
        XCTAssertEqual(item.seed, 0)
        XCTAssertEqual(item.variantID, Self.upscalerID)
        XCTAssertEqual([item.width, item.height], [600, 400])
        XCTAssertEqual(recorder.events.last, .finished(result.file))
        XCTAssertTrue(recorder.events.contains(.generating(1)))
    }

    func testNoUpscalerInstalledIsAMissingModel() async throws {
        let fixture = try makeUpscaleFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let upscaler = FakeUpscaleEngine()
        let (runner, _) = makeRunner(fixture, upscaler: upscaler)
        await assertFails(.modelMissing, runner, upscale())
        let sent = await upscaler.requests
        XCTAssertTrue(sent.isEmpty)
    }

    func testAResultOverTheCapIsRefusedBeforeTheModelIsChosen() async throws {
        let fixture = try makeUpscaleFixture()   // nothing installed: the selector would say modelMissing
        let (runner, _) = makeRunner(fixture)
        await assertFails(.upscaleTooLarge(.x2), runner, upscale(4001, 4000))
        await assertFails(.upscaleTooLarge(.x4), runner, upscale(2001, 2000, factor: .x4))
    }

    func testASourceUnder64PixelsIsTooSmall() async throws {
        let fixture = try makeUpscaleFixture()
        try installUpscaler(in: fixture)
        let (runner, _) = makeRunner(fixture)
        await assertFails(.imageTooSmall, runner, upscale(63, 300))
    }

    func testUpscaleWithoutAnImageOrFactorIsRefused() async throws {
        let fixture = try makeUpscaleFixture()
        try installUpscaler(in: fixture)
        let (runner, _) = makeRunner(fixture)
        await assertFails(.missingSource, runner, JobRequest(task: .upscale, style: .standard, prompt: "",
                                                             upscaleFactor: .x2))
        var noFactor = upscale()
        noFactor.upscaleFactor = nil
        await assertFails(.missingUpscaleFactor, runner, noFactor)
    }

    func testAChangedFileIsHashedBeforeTheRun() async throws {
        let fixture = try makeUpscaleFixture()
        try installUpscaler(in: fixture, unchecked: true)
        let upscaler = FakeUpscaleEngine()
        let (runner, _) = makeRunner(fixture, upscaler: upscaler)
        let recorder = Recorder()
        _ = try await runner.run(upscale()) { recorder.record($0) }
        let firstGenerating = recorder.events.firstIndex { if case .generating = $0 { return true }; return false }
        let lastChecking = recorder.events.lastIndex { if case .checking = $0 { return true }; return false }
        XCTAssertNotNil(lastChecking)
        XCTAssertLessThan(try XCTUnwrap(lastChecking), try XCTUnwrap(firstGenerating))
        let sent = await upscaler.requests
        XCTAssertEqual(sent.count, 1)
    }

    /// The upscaler's kept model is freed whenever the plan doesn't fit; FLUX's only when it holds one (here the 4B kept
    /// from an earlier image, which can't serve an upscale), and nothing more when it holds none.
    func testNotEnoughMemoryReleasesTheKeptModelsThenRefuses() async throws {
        for held in [nil, "flux2-klein-4b-q8"] as [String?] {
            let fixture = try makeUpscaleFixture(upscalePeak: 8 * Int64(Self.gib))
            try installUpscaler(in: fixture)
            let engine = FakeEngine(held: held), upscaler = FakeUpscaleEngine()
            let (runner, _) = makeRunner(fixture, engine: engine, upscaler: upscaler,
                                         probe: FakeProbe(physicalMemory: 64 * Self.gib, available: 2 * Self.gib))
            do {
                _ = try await runner.run(upscale()) { _ in }
                XCTFail("expected not enough memory")
            } catch let JobError.memory(needed, available) {
                XCTAssertGreaterThanOrEqual(needed, 8 * Int64(Self.gib))
                XCTAssertEqual(available, 2 * Int64(Self.gib))
            }
            let fluxReleases = await engine.releases, upscalerReleases = await upscaler.releases
            XCTAssertEqual(fluxReleases, held == nil ? 0 : 1, "FLUX holding \(held ?? "nothing")")
            XCTAssertEqual(upscalerReleases, 1)
            let sent = await upscaler.requests
            XCTAssertTrue(sent.isEmpty)
        }
    }

    /// A plan that fits as it stands frees nothing: the upscaler keeps its model for the next upscale.
    func testEnoughMemoryReleasesNothing() async throws {
        let fixture = try makeUpscaleFixture()
        try installUpscaler(in: fixture)
        let engine = FakeEngine(), upscaler = FakeUpscaleEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, upscaler: upscaler)
        _ = try await runner.run(upscale()) { _ in }
        let fluxReleases = await engine.releases, upscalerReleases = await upscaler.releases
        XCTAssertEqual(fluxReleases, 0)
        XCTAssertEqual(upscalerReleases, 0)
    }

    func testCancellingSavesNothing() async throws {
        let fixture = try makeUpscaleFixture()
        try installUpscaler(in: fixture)
        let upscaler = FakeUpscaleEngine(waitForCancel: true)
        let (runner, history) = makeRunner(fixture, upscaler: upscaler)
        let job = Task { try await runner.run(upscale()) { _ in } }
        while await upscaler.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        job.cancel()
        do {
            _ = try await job.value
            XCTFail("expected a cancel")
        } catch {
            XCTAssertEqual(error as? JobError, .cancelled)
        }
        XCTAssertTrue(outputs(fixture).isEmpty)
        let items = await history.all()
        XCTAssertTrue(items.isEmpty)
    }

    func testAFaceInTheImageRefusesNothing() async throws {
        let fixture = try makeUpscaleFixture()
        try installUpscaler(in: fixture)
        let (runner, _) = makeRunner(fixture, faces: true)
        let result = try await runner.run(upscale()) { _ in }
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.file.path))
    }

    /// Upscale takes no text: whatever text the request carries (left in the prompt field) is dropped before the
    /// content limits and the history, so it can't refuse the job or be recorded.
    func testTextOnAnUpscaleRequestIsIgnored() async throws {
        let fixture = try makeUpscaleFixture()
        try installUpscaler(in: fixture)
        let (runner, history) = makeRunner(fixture, faces: true)
        var request = upscale()
        request.prompt = "a nude portrait"
        request.originalPrompt = "nude"
        request.removeTarget = "nude person"
        let result = try await runner.run(request) { _ in }
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.file.path))
        let items = await history.all()
        XCTAssertEqual(items.first?.prompt, "")
        XCTAssertNil(items.first?.originalPrompt)
    }

    func testAMissingModelFromTheUpscalerIsAMissingModel() async throws {
        let fixture = try makeUpscaleFixture()
        try installUpscaler(in: fixture)
        let (runner, _) = makeRunner(fixture, upscaler: FakeUpscaleEngine(failure: FakeEngineError.modelFilesMissing))
        await assertFails(.modelMissing, runner, upscale())
        let (other, _) = makeRunner(fixture, upscaler: FakeUpscaleEngine(failure: FakeEngineError.boom))
        await assertFails(.engine(JobRunner.message(FakeEngineError.boom)), other, upscale())
    }

    func testCreateAndExtendStillRunOnFlux() async throws {
        let fixture = try makeUpscaleFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        try installUpscaler(in: fixture)
        let engine = FakeEngine(), upscaler = FakeUpscaleEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, upscaler: upscaler)
        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a red barn", seed: 1)) { _ in }
        _ = try await runner.run(JobRequest(task: .extend, style: .standard, prompt: "",
                                            source: JobRunnerTests.solid(400, 300, red: 0, green: 1, blue: 0),
                                            layout: .wider, seed: 1)) { _ in }
        let fluxRequests = await engine.requests
        XCTAssertEqual(fluxRequests.count, 2)
        let sent = await upscaler.requests
        XCTAssertTrue(sent.isEmpty)
    }

    private func outputs(_ fixture: Fixture) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: fixture.output.path))?.filter { !$0.hasPrefix(".") } ?? []
    }
}
