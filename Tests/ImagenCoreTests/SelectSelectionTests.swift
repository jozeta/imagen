import Foundation
import XCTest
@testable import ImagenCore

/// Click-to-select's model: SAM 2.1 Tiny, picked from the catalog's Core ML segmenters on every supported Mac, never
/// from the FLUX ladder or the upscalers; its Settings row, banner copy and disk need.
final class SelectSelectionTests: XCTestCase {
    let sam = "sam2-1-tiny"
    /// The best segmenter: the one used when installed, and the one offered when none is.
    let best = "sam2-1-large"
    let upscaler = "realesrgan-x4plus"
    let catalog = ModelCatalog.bundled
    let fluxIDs: Set<String> = ["flux2-klein-4b-q4", "flux2-klein-4b-q8", "flux2-klein-4b-bf16"]
    let supported: [MemoryTier] = [.small, .medium, .large, .xlarge]
    let gib: Int64 = 1 << 30

    func select(_ tier: MemoryTier, installed: Set<String>? = nil, catalog: ModelCatalog? = nil) throws -> Selection {
        try ModelSelector.select(style: .standard, task: .select, tier: tier, catalog: catalog ?? self.catalog,
                                 installed: installed)
    }

    /// The bundled catalog without the segmenter.
    func withoutSegmenter() throws -> ModelCatalog {
        try ModelCatalog(components: catalog.components.filter { $0.role != .segmenter },
                         variants: catalog.variants.filter { $0.engine != .coreMLSegmenter })
    }

    func testSelectPicksSAMOnEverySupportedTier() throws {
        for tier in supported {
            // Installed: the best one, the others as fallbacks; none given (what to recommend): the best of all.
            // Each case: what is installed → the one model a click uses (the best; never another as a fallback, so
            // clicks on one image never switch models and re-encode).
            let cases: [(installed: Set<String>?, order: [String])] = [
                (nil, [best]), ([sam], [sam]), (fluxIDs.union([sam, upscaler]), [sam]), ([sam, best], [best]),
            ]
            for (installed, order) in cases {
                let selection = try select(tier, installed: installed)
                XCTAssertEqual([selection.preferred.id] + selection.fallbacks.map(\.id), order, "\(tier)")
                XCTAssertEqual(selection.kind, .select)
                XCTAssertEqual(selection.maxSide, 0)
            }
            XCTAssertEqual(WorkSizes.maxSide(tier: tier, kind: .select, style: .text), 0)
        }
        XCTAssertNil(WorkSizes.maxSide(tier: .unsupported, kind: .select, style: .standard))
    }

    func testOnlyOtherModelsInstalledIsNotInstalled() {
        XCTAssertThrowsError(try select(.xlarge, installed: fluxIDs.union([upscaler]))) {
            XCTAssertEqual($0 as? SelectionError, .notInstalled(.select))
        }
    }

    func testAnUnsupportedMacCantSelect() {
        XCTAssertThrowsError(try select(.unsupported, installed: [sam])) {
            XCTAssertEqual($0 as? SelectionError, .unsupportedMac)
        }
    }

    func testNoOtherTaskPicksSAM() throws {
        for tier in supported {
            for task in ImageTask.allCases where task != .select {
                XCTAssertThrowsError(try ModelSelector.select(style: .standard, task: task, tier: tier, catalog: catalog,
                                                              installed: [sam])) {
                    XCTAssertEqual($0 as? SelectionError, .notInstalled(task))
                }
            }
        }
    }

    func testFeature() {
        XCTAssertEqual(AppFeature.select.rawValue, "select")
        XCTAssertEqual(AppFeature(task: .select), .select)
        XCTAssertEqual(AppFeature.select.task, .select)
        XCTAssertEqual(AppFeature.select.displayName, "Click to select")
        XCTAssertTrue(AppFeature.select.editsImages)
        XCTAssertFalse(AppFeature.select.makesImages)
    }

    func testAvailability() throws {
        let model = try XCTUnwrap(catalog.variant(id: sam))
        let offered = try XCTUnwrap(catalog.variant(id: best))
        for tier in supported {
            XCTAssertEqual(FeatureAvailability.of(.select, tier: tier, installed: [sam], catalog: catalog), .available(model))
            XCTAssertEqual(FeatureAvailability.of(.select, tier: tier, installed: fluxIDs, catalog: catalog),
                           .unavailable(.noModel(recommended: offered)))
        }
        XCTAssertEqual(FeatureAvailability.of(.select, tier: .unsupported, installed: [sam], catalog: catalog),
                       .unavailable(.unsupportedMac))
        XCTAssertEqual(FeatureAvailability.of(.select, tier: .medium, installed: fluxIDs, catalog: try withoutSegmenter()),
                       .unavailable(.notAvailableYet))
        XCTAssertFalse(FeatureAvailability.of(.replace, tier: .medium, installed: [sam], catalog: catalog).isAvailable)
    }

    func testTheMemoryGuardJudgesASizelessClick() throws {
        let selection = try select(.small)
        XCTAssertEqual(MemoryGuard.decide(selection, availableBytes: 4 * gib),
                       .load(LoadPlan(variant: selection.preferred, side: 0)))
        XCTAssertEqual(MemoryGuard.decide(selection, availableBytes: 3 * gib),
                       .refuse(neededBytes: 3 * gib + (selection.preferred.peak(kind: .select, side: 0) ?? 0),
                               availableBytes: 3 * gib))
        XCTAssertEqual(selection.preferred.id, best, "judged on the model a click would use")
    }

    func testSettingsRowForSAM() throws {
        let store = ModelStore(root: URL(fileURLWithPath: "/nonexistent-imagen"))
        for (memory, tier) in [(16, MemoryTier.small), (36, .medium), (64, .xlarge)] {
            let rows = ModelTable.rows(catalog: catalog, store: store, physicalMemory: UInt64(memory) << 30, tier: tier,
                                       downloads: [:])
            let segmenters = rows.filter { $0.features == [.select] }
            XCTAssertEqual(segmenters.map(\.id), [sam, "sam2-1-baseplus", best], "listed last, smallest first")
            XCTAssertEqual(rows.suffix(4).prefix(3).map(\.id), segmenters.map(\.id), "LaMa follows")
            for row in segmenters {
                XCTAssertEqual(row.featuresText, "Click to select")
                XCTAssertEqual(row.usedFor, "Editing images")
                XCTAssertEqual(row.recommendedTier, .small)
                XCTAssertEqual(row.recommendedMemoryText, "16 GB")
                XCTAssertNil(row.memoryNote, "measured")
                XCTAssertEqual(row.badges, row.id == best ? [.recommended] : [], "\(tier) \(row.id)")
            }
            XCTAssertEqual(segmenters.map(\.sizeText), ["80 MB", "166 MB", "457 MB"])
            XCTAssertEqual(segmenters.first?.action, .download(bytes: 79_644_968))
        }
    }

    func testTheGreyedOutMessageNamesSAMAndItsSize() throws {
        let model = try XCTUnwrap(catalog.variant(id: sam))
        XCTAssertEqual(StudioState.unavailableMessage(.select, reason: .noModel(recommended: model),
                                                      downloadBytes: catalog.downloadSize(of: model)),
                       "Click to select needs a selection model. Download SAM 2.1 Tiny, 80 MB, recommended for this Mac, "
                           + "to turn it on.")
    }

    /// Each file in a `.mlpackage` folder counts once more for its compiled copy: 2 × 79,644,968 + 1 GiB.
    func testTheDiskNeedCountsTheCompiledPackages() async throws {
        let scratch = try DownloadFixtures.temporaryRoot(self)
        let store = ModelStore(root: scratch.appendingPathComponent("Models"))
        StubProtocol.reset { _ in .body(status: 404, data: Data()) }
        let model = try XCTUnwrap(catalog.variant(id: sam))
        let required: Int64 = 1_233_031_760
        XCTAssertEqual(required, 2 * 79_644_968 + ModelDownloader.diskMargin)
        func downloader(_ disk: Int64) -> ModelDownloader {
            ModelDownloader(store: store, session: StubProtocol.session(), diskSpace: { _ in disk })
        }
        do {
            try await downloader(required - 1).download(model, catalog: catalog) { _ in }
            XCTFail("expected notEnoughDisk")
        } catch {
            XCTAssertEqual(error as? DownloadError, .notEnoughDisk(needed: required, available: required - 1))
        }
        XCTAssertTrue(StubProtocol.requests.isEmpty, "refused before any request")
        do {
            try await downloader(required).download(model, catalog: catalog) { _ in }
            XCTFail("the stub serves nothing")
        } catch {
            if case DownloadError.notEnoughDisk = error { XCTFail("exactly the need is enough") }
        }
        XCTAssertFalse(StubProtocol.requests.isEmpty, "went on to download")
    }
}
