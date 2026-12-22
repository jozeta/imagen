import Foundation
import XCTest
@testable import ImagenCore

/// Klein 9B is used only at the tier's full work size: when it doesn't fit there, the next model (4B) gets the full size
/// before any size is stepped down. A Mac with only 9B installed steps 9B's size down as before.
final class Klein9BFullSizeTests: XCTestCase {
    let gib: Int64 = 1 << 30
    let nineB = "flux2-klein-9b-q8", four16 = "flux2-klein-4b-bf16"

    func decide(_ tier: MemoryTier, installed: Set<String>, free: Int64) throws -> MemoryDecision {
        let selection = try ModelSelector.select(style: .standard, task: .create, tier: tier, catalog: .bundled,
                                                 installed: installed)
        return MemoryGuard.decide(selection, availableBytes: free)
    }

    func plan(_ id: String, _ side: Int) throws -> LoadPlan {
        LoadPlan(variant: try XCTUnwrap(ModelCatalog.bundled.variant(id: id)), side: side)
    }

    func testTheSelectionMarks9BAsFullSizeOnly() throws {
        let selection = try ModelSelector.select(style: .standard, task: .create, tier: .large, catalog: .bundled,
                                                 installed: [nineB, four16])
        XCTAssertEqual(selection.fullSizeOnly, [nineB])
        let small = try ModelSelector.select(style: .standard, task: .create, tier: .small, catalog: .bundled,
                                             installed: ["flux2-klein-4b-q4", nineB])
        XCTAssertEqual(small.fullSizeOnly, [], "an unlisted 9B is a last resort, stepped down like any other")
        XCTAssertEqual(try ModelSelector.select(style: .standard, task: .create, tier: .large, catalog: .bundled)
            .fullSizeOnly, [])
    }

    /// 32 GiB free on Large: 9B needs 32.0 + 3.2 GB at 1536, 4B bf16 30.0 + 3.2 GB fits there.
    func testTooLittleFreeMemoryUses4BAtFullSizeInsteadOfASmaller9B() throws {
        XCTAssertEqual(try decide(.large, installed: [nineB, four16], free: 32 * gib), .load(try plan(four16, 1536)))
    }

    func testEnoughMemoryUses9BAtFullSize() throws {
        XCTAssertEqual(try decide(.large, installed: [nineB, four16], free: 48 * gib), .load(try plan(nineB, 1536)))
        XCTAssertEqual(try decide(.xlarge, installed: [nineB, four16], free: 80 * gib), .load(try plan(nineB, 2048)))
    }

    /// Only 9B installed: it is the only model, so its size steps down as today, with the "made smaller" note.
    func testOnly9BInstalledStepsDownAsBefore() throws {
        XCTAssertEqual(try decide(.large, installed: [nineB], free: 32 * gib),
                       .steppedDown(to: try plan(nineB, 1024), from: try plan(nineB, 1536)))
        XCTAssertEqual(try decide(.medium, installed: [nineB], free: 21 * gib),
                       .steppedDown(to: try plan(nineB, 768), from: try plan(nineB, 1024)))
    }

    /// When even the full-size 4B doesn't fit, the 4B ladder steps down as today.
    func testThe4BLadderStillStepsDown() throws {
        XCTAssertEqual(try decide(.large, installed: [nineB, four16], free: 30 * gib),
                       .steppedDown(to: try plan(four16, 1024), from: try plan(four16, 1536)))
    }

    /// ✨ Improve uses 9B's text encoder only when Generate Image would use 9B now, at the tier's full size, so the
    /// encoder that rewrites the prompt is the one that makes the image.
    func testImproveFollowsTheModelGenerateImageWouldUse() throws {
        let selection = try ModelSelector.select(style: .standard, task: .create, kind: .improve, tier: .large,
                                                 catalog: .bundled, installed: [nineB, four16])
        // 9B's Improve alone (9.4 GB) fits in 30 GiB, its 1536 image (32.0 GB) doesn't: Improve runs on 4B.
        XCTAssertEqual(MemoryGuard.decide(selection, availableBytes: 30 * gib), .load(try plan(four16, 0)))
        XCTAssertEqual(MemoryGuard.decide(selection, availableBytes: 40 * gib), .load(try plan(nineB, 0)))
    }

    /// With reference images Generate Image runs reference work (1024 on Large, 1536 on Extra large), so Improve follows
    /// that: on Large 9B's reference work at 1024 (24.4 GB) fits in 30 GiB and Improve runs on 9B, as Generate Image
    /// will; on Extra large 9B has no reference peak at 1536, so Generate Image never uses it there, and neither does
    /// Improve.
    func testImproveWithReferencesFollowsReferenceWork() throws {
        let large = try ModelSelector.select(style: .standard, task: .create, kind: .improve, improving: .reference,
                                             tier: .large, catalog: .bundled, installed: [nineB, four16])
        XCTAssertEqual(MemoryGuard.decide(large, availableBytes: 30 * gib), .load(try plan(nineB, 0)))
        let xlarge = try ModelSelector.select(style: .standard, task: .create, kind: .improve, improving: .reference,
                                              tier: .xlarge, catalog: .bundled, installed: [nineB, four16])
        XCTAssertEqual(MemoryGuard.decide(xlarge, availableBytes: 60 * gib), .load(try plan(four16, 0)))
    }

    func testRefusalNamesTheCheapestOption() throws {
        guard case let .refuse(needed, _) = try decide(.large, installed: [nineB, "flux2-klein-4b-q4"], free: 2 * gib) else {
            return XCTFail("expected a refusal")
        }
        let fourBit = try XCTUnwrap(ModelCatalog.bundled.variant(id: "flux2-klein-4b-q4"))
        XCTAssertEqual(needed, try XCTUnwrap(fourBit.peak(kind: .create, side: 512)) + 3 * gib)
    }
}

extension JobRunnerTests {
    /// The previous job's 9B is still loaded, so 9B doesn't fit on the first look: the engine releases it and 9B is
    /// judged again, instead of the job quietly going to 4B.
    func testA9BJobReleasesTheLoadedModelBeforeFallingBackTo4B() async throws {
        let base = try makeFixture()
        let fourB = try XCTUnwrap(base.catalog.variant(id: "flux2-klein-4b-bf16"))
        var nineB = fourB
        nineB.id = "flux2-klein-9b-q8"
        nineB.componentIDs = ["c-flux2-klein-4b-q8"]
        nineB.peaks = fourB.peaks.map { PeakMemory(kind: $0.kind, side: $0.side, bytes: $0.bytes * 2) }
        let catalog = try ModelCatalog(components: base.catalog.components, variants: [fourB, nineB])
        let fixture = Fixture(catalog: catalog, contents: base.contents, store: base.store, output: base.output,
                              historyFile: base.historyFile)
        try install("flux2-klein-4b-bf16", in: fixture)
        try install("flux2-klein-4b-q8", in: fixture)
        // 9B at 1536 needs ≈ 38.2 GiB with headroom: it fits in 60 GiB free, not in the 25 GiB left beside the loaded
        // model, where the 4B at 1536 (≈ 20.6 GiB) would.
        let memory = ResidentMemory(physicalMemory: 48 * Self.gib, free: 60 * Self.gib, resident: 35 * Self.gib)
        let engine = FakeEngine(memory: memory)
        let (runner, _) = makeRunner(fixture, engine: engine, probe: memory)

        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a dog")) { _ in }

        let releases = await engine.releases
        XCTAssertEqual(releases, 1)
        let sent = await engine.requests
        XCTAssertEqual(sent.map(\.variant.id), ["flux2-klein-9b-q8", "flux2-klein-9b-q8"])
        XCTAssertEqual(sent.map(\.width), [1536, 1536])
    }
}
