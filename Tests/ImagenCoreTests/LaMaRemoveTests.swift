import CoreGraphics
import XCTest
@testable import ImagenCore

/// LaMa fills Remove's brushed area (docs/superpowers/specs/2026-12-22-lama-remove.md).
final class LaMaCatalogTests: XCTestCase {
    func testLaMaIsInTheCatalog() throws {
        let catalog = ModelCatalog.bundled
        let lama = try XCTUnwrap(catalog.variant(id: "lama"))
        XCTAssertEqual(lama.engine, .coreMLInpainter)
        XCTAssertEqual(lama.tasks, [.remove])
        XCTAssertEqual(lama.quantization, .fp32)
        XCTAssertEqual(lama.licence, "Apache-2.0")
        XCTAssertEqual(lama.peaks, [PeakMemory(kind: .erase, side: 0, bytes: 1_651_250_000)])
        let component = try XCTUnwrap(catalog.components(of: lama).first)
        XCTAssertEqual(component.role, .inpainter)
        XCTAssertEqual(component.revision, "5ed76e3799ab4cad31381750d29880c267477e18")
        XCTAssertEqual(component.files.first { $0.path.hasSuffix("weight.bin") }?.sha256,
                       "d0541f6044a94cd4982bfdac074fc1ccfe11d8f1f590c299d6b5071b501fc184")
    }

    func testEraseWorkPicksLaMaAndFLUXRemoveNeverDoes() throws {
        let selection = try ModelSelector.select(style: .standard, task: .remove, kind: .erase, tier: .small,
                                                 catalog: .bundled, installed: ["lama"])
        XCTAssertEqual(selection.preferred.id, "lama")
        XCTAssertThrowsError(try ModelSelector.select(style: .standard, task: .remove, tier: .small,
                                                      catalog: .bundled, installed: ["lama"]))
    }

    func testRemoveIsAvailableWithLaMaAlone() {
        let availability = FeatureAvailability.of(.remove, tier: .small, installed: ["lama"], catalog: .bundled)
        guard case let .available(variant) = availability else { return XCTFail("\(availability)") }
        XCTAssertEqual(variant.id, "lama")
    }
}

/// Records what it was asked to fill and answers with a solid patch of the same size.
final class FakeInpaintEngine: InpaintEngine, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [InpaintRequest] = []
    private(set) var released = 0
    var failure: Error?

    func inpaint(_ request: InpaintRequest) async throws -> CGImage {
        lock.withLock { requests.append(request) }
        if let failure { throw failure }
        return JobRunnerTests.solid(request.image.width, request.image.height, red: 1, green: 0, blue: 0)
    }

    func releaseMemory() async {
        lock.withLock { released += 1 }
    }
}

extension JobRunnerTests {
    /// The fixture catalog with LaMa added (installed when asked).
    func laMaFixture(installed: Bool = true) throws -> Fixture {
        var fixture = try makeFixture()
        let lama = try XCTUnwrap(ModelCatalog.bundled.variant(id: "lama"))
        let data = DownloadFixtures.bytes(80, seed: 9)
        fixture.contents["lama.bin"] = data
        var component = DownloadFixtures.component("c-lama", installPath: "inpainters/lama",
                                                   files: [DownloadFixtures.file("lama.bin", content: data)])
        component.role = .inpainter
        var variant = lama
        variant.componentIDs = ["c-lama"]
        fixture.catalog = try ModelCatalog(components: fixture.catalog.components + [component],
                                           variants: fixture.catalog.variants + [variant])
        if installed { try install("lama", in: fixture) }
        return fixture
    }

    func testRemoveFillsWithLaMaWhenItIsInstalled() async throws {
        let fixture = try laMaFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(), inpainter = FakeInpaintEngine()
        let (runner, history) = makeRunner(fixture, engine: engine, inpainter: inpainter,
                                           objectNamer: NamedAreas(answer: "lamp post").name)
        let source = Self.solid(3000, 2000, red: 0, green: 1, blue: 0)
        let url = try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "", source: source,
                                                  strokes: [centreStroke])) { _ in }

        let started = await engine.started
        XCTAssertFalse(started, "FLUX isn't used")
        let sent = try XCTUnwrap(inpainter.requests.first)
        XCTAssertEqual(sent.variant.id, "lama")
        XCTAssertEqual(sent.mask.width, sent.image.width)
        XCTAssertEqual(sent.mask.height, sent.image.height)
        let saved = try ImageLoader.load(url)
        XCTAssertEqual(saved.width, 3000)
        XCTAssertEqual(pixel(saved, 1500, 1000), [255, 0, 0, 255], "the fill is blended in")
        XCTAssertEqual(pixel(saved, 10, 10), pixel(source, 10, 10), "the rest is untouched")
        let items = await history.all()
        XCTAssertEqual(items.map(\.variantID), ["lama"])
    }

    /// A person is always removed whole, by FLUX ("remove the person"), never filled in part.
    func testAPersonIsStillRemovedByFLUX() async throws {
        let fixture = try laMaFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(), inpainter = FakeInpaintEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, inpainter: inpainter,
                                     objectNamer: NamedAreas(answer: ObjectNamer.personName).name)
        _ = try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "",
                                            source: Self.solid(3000, 2000, red: 0, green: 1, blue: 0),
                                            strokes: [centreStroke])) { _ in }
        XCTAssertTrue(inpainter.requests.isEmpty)
        let sent = await engine.requests
        XCTAssertEqual(sent.first?.prompt, "remove the person")
    }

    func testWithoutLaMaRemoveStaysOnFLUX() async throws {
        let fixture = try laMaFixture(installed: false)
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(), inpainter = FakeInpaintEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, inpainter: inpainter)
        _ = try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "",
                                            source: Self.solid(3000, 2000, red: 0, green: 1, blue: 0),
                                            strokes: [centreStroke])) { _ in }
        XCTAssertTrue(inpainter.requests.isEmpty)
        let started = await engine.started
        XCTAssertTrue(started)
    }

    /// LaMa runs beside FLUX's kept model when both fit: FLUX keeps it for the next job.
    func testLaMaLeavesFLUXLoadedWhenItFits() async throws {
        let fixture = try laMaFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(held: "flux2-klein-4b-bf16", heldRoot: fixture.store.root)
        let (runner, _) = makeRunner(fixture, engine: engine, inpainter: FakeInpaintEngine(),
                                     objectNamer: NamedAreas(answer: "lamp post").name)
        _ = try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "",
                                            source: Self.solid(3000, 2000, red: 0, green: 1, blue: 0),
                                            strokes: [centreStroke])) { _ in }
        let releases = await engine.releases
        XCTAssertEqual(releases, 0)
    }

    /// A LaMa that fails (a broken install, a compile this macOS refuses, an area too thin for its square) gives way to
    /// FLUX when FLUX can do the Remove.
    func testAFailingLaMaGivesWayToFLUX() async throws {
        let fixture = try laMaFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(), inpainter = FakeInpaintEngine()
        inpainter.failure = FakeEngineError.boom
        let (runner, _) = makeRunner(fixture, engine: engine, inpainter: inpainter,
                                     objectNamer: NamedAreas(answer: "lamp post").name)
        _ = try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "",
                                            source: Self.solid(3000, 2000, red: 0, green: 1, blue: 0),
                                            strokes: [centreStroke])) { _ in }
        let sent = await engine.requests
        XCTAssertEqual(sent.first?.prompt, "remove the lamp post")
    }

    /// Without FLUX, LaMa's failure is the job's.
    func testAFailingLaMaAloneFailsTheJob() async throws {
        let fixture = try laMaFixture()
        let inpainter = FakeInpaintEngine()
        inpainter.failure = FakeEngineError.boom
        let (runner, _) = makeRunner(fixture, inpainter: inpainter, objectNamer: NamedAreas(answer: "lamp post").name)
        do {
            _ = try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "",
                                                source: Self.solid(3000, 2000, red: 0, green: 1, blue: 0),
                                                strokes: [centreStroke])) { _ in }
            XCTFail("expected the engine's failure")
        } catch JobError.engine {}
    }
}
