import Foundation
import XCTest
@testable import ImagenCore

/// Klein 9B is used only at the tier's full work size: when it doesn't fit there, the next model (4B) gets the full size
/// before any size is stepped down. A Mac with only 9B installed steps 9B's size down as before.
final class Klein9BFullSizeTests: XCTestCase {
    let gib: Int64 = 1 << 30
    let nine16 = "flux2-klein-9b-bf16", nine8 = "flux2-klein-9b-q8", four16 = "flux2-klein-4b-bf16"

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
                                                 installed: [nine16, nine8, four16])
        XCTAssertEqual(selection.fullSizeOnly, [nine16, nine8])
        let small = try ModelSelector.select(style: .standard, task: .create, tier: .small, catalog: .bundled,
                                             installed: ["flux2-klein-4b-q4", nine8])
        XCTAssertEqual(small.fullSizeOnly, [], "an unlisted 9B is a last resort, stepped down like any other")
        XCTAssertEqual(try ModelSelector.select(style: .standard, task: .create, tier: .large, catalog: .bundled)
            .fullSizeOnly, [])
    }

    /// A 48 GB-class Mac (40 GiB free) with the provisional peaks: 9B bf16 needs 56 GB at 1536, 4B bf16 fits there.
    func testA48GBMacUses4BAtFullSizeInsteadOfASmaller9B() throws {
        XCTAssertEqual(try decide(.large, installed: [nine16, four16], free: 40 * gib), .load(try plan(four16, 1536)))
        XCTAssertEqual(try decide(.large, installed: [nine16, nine8, four16], free: 40 * gib),
                       .load(try plan(four16, 1536)), "9B 8-bit at 1536 (45 GB) doesn't fit either")
    }

    func testAmpleMemoryUses9BAtFullSize() throws {
        XCTAssertEqual(try decide(.large, installed: [nine16, four16], free: 80 * gib), .load(try plan(nine16, 1536)))
        // The bf16 9B doesn't fit at 1536 but the 8-bit one does: the 8-bit 9B at the full size.
        XCTAssertEqual(try decide(.large, installed: [nine16, nine8, four16], free: 48 * gib), .load(try plan(nine8, 1536)))
    }

    /// Only 9B installed: it is the only model, so its size steps down as today, with the "made smaller" note.
    func testOnly9BInstalledStepsDownAsBefore() throws {
        XCTAssertEqual(try decide(.large, installed: [nine16], free: 40 * gib),
                       .steppedDown(to: try plan(nine16, 768), from: try plan(nine16, 1536)))
    }

    /// When even the full-size 4B doesn't fit, the 4B ladder steps down as today.
    func testThe4BLadderStillStepsDown() throws {
        XCTAssertEqual(try decide(.large, installed: [nine16, four16], free: 30 * gib),
                       .steppedDown(to: try plan(four16, 1024), from: try plan(four16, 1536)))
    }

    func testRefusalNamesTheCheapestOption() throws {
        guard case let .refuse(needed, _) = try decide(.large, installed: [nine16, "flux2-klein-4b-q4"], free: 2 * gib) else {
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
        nineB.id = "flux2-klein-9b-bf16"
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
        XCTAssertEqual(sent.map(\.variant.id), ["flux2-klein-9b-bf16", "flux2-klein-9b-bf16"])
        XCTAssertEqual(sent.map(\.width), [1536, 1536])
    }
}
