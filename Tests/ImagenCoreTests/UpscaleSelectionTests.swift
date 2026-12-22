import XCTest
@testable import ImagenCore

/// Upscale's model: picked from the catalog's Core ML upscalers on every supported Mac, never from the FLUX ladder.
final class UpscaleSelectionTests: XCTestCase {
    let upscaler = "realesrgan-x4plus"
    let catalog = ModelCatalog.bundled
    let fluxIDs: Set<String> = ["flux2-klein-4b-q4", "flux2-klein-4b-q8", "flux2-klein-4b-bf16"]
    let supported: [MemoryTier] = [.small, .medium, .large, .xlarge]
    let gib: Int64 = 1 << 30

    func select(_ tier: MemoryTier, installed: Set<String>? = nil, catalog: ModelCatalog? = nil) throws -> Selection {
        try ModelSelector.select(style: .standard, task: .upscale, tier: tier, catalog: catalog ?? self.catalog,
                                 installed: installed)
    }

    /// The bundled catalog without the upscaler.
    func fluxOnly() throws -> ModelCatalog {
        try ModelCatalog(components: catalog.components.filter { $0.role != .upscaler },
                         variants: catalog.variants.filter { $0.engine == .flux2 })
    }

    func testUpscaleSelectsTheUpscalerOnEverySupportedTier() throws {
        for tier in supported {
            for installed in [nil, [upscaler], fluxIDs.union([upscaler])] as [Set<String>?] {
                let selection = try select(tier, installed: installed)
                XCTAssertEqual(selection.preferred.id, upscaler, "\(tier)")
                XCTAssertEqual(selection.fallbacks, [])
                XCTAssertEqual(selection.kind, .upscale)
                XCTAssertEqual(selection.maxSide, 0)
            }
            XCTAssertEqual(WorkSizes.maxSide(tier: tier, kind: .upscale, style: .text), 0)
        }
        XCTAssertNil(WorkSizes.maxSide(tier: .unsupported, kind: .upscale, style: .standard))
    }

    func testOnlyFluxInstalledIsNotInstalled() {
        XCTAssertThrowsError(try select(.xlarge, installed: fluxIDs)) {
            XCTAssertEqual($0 as? SelectionError, .notInstalled(.upscale))
        }
    }

    func testAnUnsupportedMacCantUpscale() {
        XCTAssertThrowsError(try select(.unsupported, installed: [upscaler])) {
            XCTAssertEqual($0 as? SelectionError, .unsupportedMac)
        }
    }

    func testACatalogWithoutAnUpscalerHasNoUpscale() throws {
        let catalog = try fluxOnly()
        XCTAssertThrowsError(try select(.medium, catalog: catalog)) {
            XCTAssertEqual($0 as? SelectionError, .featureUnavailable(.upscale))
        }
    }

    func testUpscalersFollowCatalogOrder() throws {
        var second = try XCTUnwrap(catalog.variant(id: upscaler))
        second.id = "second-upscaler"
        let catalog = try ModelCatalog(components: catalog.components, variants: catalog.variants + [second])
        let both = try select(.small, catalog: catalog)
        XCTAssertEqual([both.preferred.id] + both.fallbacks.map(\.id), [upscaler], "equal rank: catalog order, no fallback")
        XCTAssertEqual(try select(.small, installed: ["second-upscaler"], catalog: catalog).preferred.id, "second-upscaler")
    }

    func testFluxTasksNeverPickTheUpscaler() throws {
        for tier in supported {
            for task in ImageTask.allCases where task.engine == .flux2 {
                XCTAssertThrowsError(try ModelSelector.select(style: .standard, task: task, tier: tier, catalog: catalog,
                                                              installed: [upscaler])) {
                    XCTAssertEqual($0 as? SelectionError, .notInstalled(task))
                }
                let all = try ModelSelector.select(style: .standard, task: task, tier: tier, catalog: catalog)
                XCTAssertFalse(([all.preferred] + all.fallbacks).contains { $0.id == upscaler })
            }
        }
    }

    func testAvailability() throws {
        let model = try XCTUnwrap(catalog.variant(id: upscaler))
        for tier in supported {
            XCTAssertEqual(FeatureAvailability.of(.upscale, tier: tier, installed: [upscaler], catalog: catalog),
                           .available(model))
            XCTAssertEqual(FeatureAvailability.of(.upscale, tier: tier, installed: fluxIDs, catalog: catalog),
                           .unavailable(.noModel(recommended: model)))
        }
        XCTAssertEqual(FeatureAvailability.of(.upscale, tier: .unsupported, installed: [upscaler], catalog: catalog),
                       .unavailable(.unsupportedMac))
        XCTAssertEqual(FeatureAvailability.of(.upscale, tier: .medium, installed: fluxIDs, catalog: try fluxOnly()),
                       .unavailable(.notAvailableYet))
        XCTAssertFalse(FeatureAvailability.of(.generate, tier: .medium, installed: [upscaler], catalog: catalog).isAvailable)
    }

    func testTheMemoryGuardJudgesUpscaleLikeImprove() throws {
        let selection = try select(.small)
        XCTAssertEqual(MemoryGuard.decide(selection, availableBytes: 6 * gib),
                       .load(LoadPlan(variant: selection.preferred, side: 0)))
        XCTAssertEqual(MemoryGuard.decide(selection, availableBytes: 4 * gib),
                       .refuse(neededBytes: 5 * gib, availableBytes: 4 * gib))
    }

    func testSettingsRowForTheUpscaler() throws {
        let store = ModelStore(root: URL(fileURLWithPath: "/nonexistent-imagen"))
        for (memory, tier) in [(16, MemoryTier.small), (36, .medium), (64, .xlarge)] {
            let rows = ModelTable.rows(catalog: catalog, store: store, physicalMemory: UInt64(memory) << 30, tier: tier,
                                       downloads: [:])
            let row = try XCTUnwrap(rows.first { $0.id == upscaler })
            XCTAssertEqual(row.features, [.upscale])
            XCTAssertEqual(row.featuresText, "Upscale")
            XCTAssertEqual(row.usedFor, "Editing images")
            XCTAssertEqual(row.sizeText, "31 MB")
            XCTAssertEqual(row.recommendedTier, .small)
            XCTAssertEqual(row.recommendedMemoryText, "16 GB")
            XCTAssertEqual(row.badges, [.recommended], "\(tier)")
            XCTAssertEqual(row.action, .download(bytes: 30_996_079))
        }
        let unsupported = ModelTable.rows(catalog: catalog, store: store, physicalMemory: 8 << 30, tier: .unsupported,
                                          downloads: [:])
        XCTAssertEqual(unsupported.first { $0.id == upscaler }?.badges, [.needsMoreMemory],
                       "as the smallest FLUX model on a Mac under 16 GB")
    }

    func testTheGreyedOutMessageNamesTheUpscalerAndItsSize() throws {
        let model = try XCTUnwrap(catalog.variant(id: upscaler))
        XCTAssertEqual(StudioState.unavailableMessage(.upscale, reason: .noModel(recommended: model),
                                                      downloadBytes: catalog.downloadSize(of: model)),
                       "Upscale needs an upscaling model. Download Real-ESRGAN x4plus, 31 MB, recommended for this Mac, to "
                           + "turn it on.")
    }
}
