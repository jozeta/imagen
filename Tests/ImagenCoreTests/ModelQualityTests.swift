import XCTest
@testable import ImagenCore

/// Good / Better / Best: each catalog model's quality, shown in Settings → Models, and the order the app picks among
/// installed models of one kind (the best that fits this Mac first).
final class ModelQualityTests: XCTestCase {
    let catalog = ModelCatalog.bundled

    func testEveryBundledModelHasAQuality() {
        for variant in catalog.variants { XCTAssertNotNil(variant.quality, variant.id) }
        let quality = { (id: String) in self.catalog.variant(id: id)?.quality }
        XCTAssertEqual(quality("flux2-klein-4b-q4"), .good)
        XCTAssertEqual(quality("flux2-klein-4b-q8"), .better)
        XCTAssertEqual(quality("flux2-klein-4b-bf16"), .better)
        XCTAssertEqual(quality("flux2-klein-9b-q8"), .best)
        XCTAssertEqual(quality("zimage-turbo"), .good)
        XCTAssertEqual(quality("sam2-1-tiny"), .good)
        XCTAssertEqual(quality("realesrgan-x4plus"), .good)
    }

    func testQualityOrderAndNames() {
        XCTAssertLessThan(ModelQuality.good, .better)
        XCTAssertLessThan(ModelQuality.better, .best)
        XCTAssertEqual(ModelQuality.allCases.map(\.displayName), ["Good", "Better", "Best"])
        XCTAssertEqual(ModelQuality.allCases.map(\.stars), [1, 2, 3])
    }

    func testTheModelsTableShowsIt() throws {
        let rows = ModelTable.rows(catalog: catalog, store: ModelStore(root: URL(fileURLWithPath: "/nonexistent-imagen")),
                                   physicalMemory: 64 << 30, tier: .xlarge, downloads: [:])
        let nineB = try XCTUnwrap(rows.first { $0.id == "flux2-klein-9b-q8" })
        XCTAssertEqual(nineB.qualityText, "Best")
        // Only the segmenter the app would pick is recommended; the others are there to choose.
        let segmenters = rows.filter { $0.variant.engine == .coreMLSegmenter }
        XCTAssertEqual(segmenters.filter { $0.badges.contains(.recommended) }.map(\.id), ["sam2-1-large"])
        XCTAssertEqual(rows.first { $0.id == "realesrgan-x4plus" }?.badges.contains(.recommended), true)
    }

    /// Measured on an M5 Pro (SelectGPUTests/testPeak, highest of three runs; × 1.25 over 0.4 GiB, else 0.5 GiB).
    func testLargerSegmentersAreMeasured() {
        XCTAssertEqual(catalog.variant(id: "sam2-1-baseplus")?.quality, .better)
        XCTAssertEqual(catalog.variant(id: "sam2-1-large")?.quality, .best)
        XCTAssertEqual(catalog.variant(id: "sam2-1-baseplus")?.peak(kind: .select, side: 0), 536_870_912)
        XCTAssertEqual(catalog.variant(id: "sam2-1-large")?.peak(kind: .select, side: 0), 720_016_860)
        XCTAssertFalse(catalog.variants.contains { $0.engine == .coreMLSegmenter && $0.hasProvisionalPeaks })
    }

    /// Two segmenters, the better one listed second: the better installed one is used, with no other as a fallback.
    func testTheBestInstalledSegmenterIsUsed() throws {
        let tiny = try XCTUnwrap(catalog.variant(id: "sam2-1-tiny"))
        var large = tiny
        large.id = "sam-large"
        large.quality = .best
        let twoSAMs = try ModelCatalog(components: catalog.components, variants: catalog.variants + [large])
        let both = try ModelSelector.select(style: .standard, task: .select, tier: .small, catalog: twoSAMs,
                                            installed: [tiny.id, large.id])
        XCTAssertEqual(both.preferred.id, "sam-large")
        XCTAssertEqual(both.fallbacks.map(\.id), [])
        let onlyTiny = try ModelSelector.select(style: .standard, task: .select, tier: .small, catalog: twoSAMs,
                                                installed: [tiny.id])
        XCTAssertEqual(onlyTiny.preferred.id, tiny.id)
    }

    /// An Uncensored model meant for more memory than the tier comes after one that fits, however good it is.
    func testTheBestUncensoredModelThatFitsIsUsed() throws {
        let turbo = try XCTUnwrap(catalog.variant(id: "zimage-turbo"))
        var big = turbo
        big.id = "zimage-big"
        big.quality = .best
        big.peaks = turbo.peaks.filter { $0.kind == .create }.map { PeakMemory(kind: $0.kind, side: $0.side, bytes: $0.bytes + (8 << 30)) }
        XCTAssertGreaterThan(try XCTUnwrap(WorkSizes.recommendedTier(for: big)), .large)
        let both = try ModelCatalog(components: catalog.components, variants: catalog.variants + [big])
        let select = { (tier: MemoryTier) in
            try ModelSelector.select(style: .adultPhoto, task: .create, tier: tier, catalog: both,
                                     installed: [turbo.id, big.id]).preferred.id
        }
        XCTAssertEqual(try select(.large), turbo.id)
        XCTAssertEqual(try select(.xlarge), big.id)
    }

    /// Turbo at bf16: the same download, measured on an M5 Pro (scripts/measure-zimage-peaks.sh), meant for 64 GB; on
    /// a 48 GB Mac the 4-bit model is used. (8-bit was measured too, slower than bf16 at the same memory, and left out.)
    func testTurboPrecisions() throws {
        let ids = ["zimage-turbo", "zimage-turbo-bf16"]
        let variants = try ids.map { try XCTUnwrap(catalog.variant(id: $0)) }
        XCTAssertEqual(variants.map(\.quality), [.good, .best])
        XCTAssertEqual(variants.map(\.quantization), [.q4, .bf16])
        XCTAssertEqual(Set(variants.map(\.componentIDs)).count, 1, "one download")
        XCTAssertFalse(variants.contains(where: \.hasProvisionalPeaks))
        XCTAssertEqual(variants.map { WorkSizes.recommendedTier(for: $0) }, [.large, .xlarge])
        let pick = { (tier: MemoryTier) in
            try ModelSelector.select(style: .adultPhoto, task: .create, tier: tier, catalog: self.catalog,
                                     installed: Set(ids)).preferred.id
        }
        XCTAssertEqual(try pick(.large), "zimage-turbo")
        XCTAssertEqual(try pick(.xlarge), "zimage-turbo-bf16")
    }

    /// bf16 is used only at the tier's full size; short of memory, the 4-bit model steps down instead of bf16 shrinking.
    func testBF16IsUsedOnlyAtFullSize() throws {
        let selection = try ModelSelector.select(style: .adultPhoto, task: .create, tier: .xlarge, catalog: catalog,
                                                 installed: ["zimage-turbo", "zimage-turbo-bf16"])
        XCTAssertEqual(selection.fullSizeOnly, ["zimage-turbo-bf16"])
        let plan = { (gigabytes: Int64) in MemoryGuard.decide(selection, availableBytes: gigabytes * 1_000_000_000).plan }
        XCTAssertEqual(plan(60).map { [$0.variant.id, "\($0.side)"] }, ["zimage-turbo-bf16", "1536"])
        XCTAssertEqual(plan(48).map { [$0.variant.id, "\($0.side)"] }, ["zimage-turbo", "1024"])
    }
}
