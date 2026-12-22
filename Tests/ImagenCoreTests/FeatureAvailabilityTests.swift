import XCTest
@testable import ImagenCore

/// Which features work with the models on this Mac, and the memory each model is meant for.
final class FeatureAvailabilityTests: XCTestCase {
    let fourBit = "flux2-klein-4b-q4", eightBit = "flux2-klein-4b-q8", bf16 = "flux2-klein-4b-bf16"
    let catalog = ModelCatalog.bundled

    func availability(_ feature: AppFeature, _ tier: MemoryTier, installed: Set<String>) -> FeatureAvailability {
        FeatureAvailability.of(feature, tier: tier, installed: installed, catalog: catalog)
    }

    func testNothingInstalledRecommendsTheTiersModel() throws {
        let expected: [MemoryTier: String] = [.small: fourBit, .medium: eightBit, .large: bf16, .xlarge: bf16]
        for (tier, id) in expected {
            for feature in AppFeature.flux {
                let recommended = try XCTUnwrap(catalog.variant(id: id))
                XCTAssertEqual(availability(feature, tier, installed: []), .unavailable(.noModel(recommended: recommended)),
                               "\(feature) on \(tier)")
            }
        }
    }

    func testOnlyQ4OnAnExtraLargeMacStillWorks() throws {
        for feature in AppFeature.flux {
            XCTAssertEqual(availability(feature, .xlarge, installed: [fourBit]), .available(try XCTUnwrap(catalog.variant(id: fourBit))))
        }
    }

    func testQ8OnAMediumMac() throws {
        let model = try XCTUnwrap(catalog.variant(id: eightBit))
        for feature in AppFeature.flux {
            XCTAssertEqual(availability(feature, .medium, installed: [fourBit, eightBit]), .available(model))
            XCTAssertTrue(availability(feature, .medium, installed: [eightBit]).isAvailable)
        }
    }

    func testOnlyABiggerModelThanTheTiersIsStillUsable() throws {
        // The memory guard decides at job time whether it fits.
        XCTAssertEqual(availability(.generate, .small, installed: [bf16]), .available(try XCTUnwrap(catalog.variant(id: bf16))))
    }

    func testTheTiersOwnModelWinsOverABiggerOne() throws {
        XCTAssertEqual(availability(.generate, .medium, installed: [fourBit, bf16]),
                       .available(try XCTUnwrap(catalog.variant(id: fourBit))))
    }

    func testAnUnsupportedMacHasNothing() {
        for feature in AppFeature.flux {
            XCTAssertEqual(availability(feature, .unsupported, installed: [fourBit, eightBit, bf16]), .unavailable(.unsupportedMac))
        }
    }

    func testAFeatureNoModelInTheCatalogDoesIsNotAvailableYet() throws {
        let createOnly = catalog.variants.map { variant -> ModelVariant in
            var copy = variant
            if copy.engine == .flux2 { copy.tasks = [.create] }
            return copy
        }
        let catalog = try ModelCatalog(variants: createOnly)
        XCTAssertEqual(FeatureAvailability.of(.instruct, tier: .medium, installed: [eightBit], catalog: catalog),
                       .unavailable(.notAvailableYet))
        XCTAssertTrue(FeatureAvailability.of(.generate, tier: .medium, installed: [eightBit], catalog: catalog).isAvailable)
    }

    /// An installed model whose catalog entry doesn't list `extend` doesn't turn Extend on: the tier's own is offered.
    func testExtendNeedsAnInstalledModelThatListsIt() throws {
        let withoutExtendOnQ4 = catalog.variants.map { variant -> ModelVariant in
            var copy = variant
            if copy.id == fourBit { copy.tasks.remove(.extend) }
            return copy
        }
        let catalog = try ModelCatalog(variants: withoutExtendOnQ4)
        let recommended = try XCTUnwrap(catalog.variant(id: eightBit))
        XCTAssertEqual(FeatureAvailability.of(.extend, tier: .medium, installed: [fourBit], catalog: catalog),
                       .unavailable(.noModel(recommended: recommended)))
        XCTAssertTrue(FeatureAvailability.of(.replace, tier: .medium, installed: [fourBit], catalog: catalog).isAvailable)
        XCTAssertEqual(FeatureAvailability.of(.extend, tier: .medium, installed: [fourBit, eightBit], catalog: catalog),
                       .available(recommended))
    }

    func testFeaturesFollowTheTasks() {
        XCTAssertEqual(AppFeature.allCases.map(\.task), [.create, .replace, .remove, .instruct, .extend, .create, .upscale,
                                                         .select, .create])
        XCTAssertEqual(AppFeature.allCases.map(\.displayName),
                       ["Generate Image", "Replace", "Remove", "Edit by instruction", "Extend", "Improve prompt", "Upscale",
                        "Click to select", "Uncensored content"])
        XCTAssertEqual(AppFeature(task: .upscale), .upscale)
        XCTAssertTrue(AppFeature.upscale.editsImages)
        XCTAssertFalse(AppFeature.upscale.makesImages)
        XCTAssertEqual(AppFeature(task: .extend), .extend)
        XCTAssertTrue(AppFeature.extend.editsImages)
        XCTAssertFalse(AppFeature.extend.makesImages)
        for task in ImageTask.allCases { XCTAssertEqual(AppFeature(task: task).task, task) }
    }

    // MARK: - Recommended memory

    func testRecommendedTierIsTheSmallestTierThatPicksTheModel() {
        XCTAssertEqual(WorkSizes.recommendedTier(forVariantID: fourBit), .small)
        XCTAssertEqual(WorkSizes.recommendedTier(forVariantID: eightBit), .medium)
        XCTAssertEqual(WorkSizes.recommendedTier(forVariantID: bf16), .large)
        XCTAssertNil(WorkSizes.recommendedTier(forVariantID: "something-else"))
    }

    func testTiersStartAtTheirMemory() {
        let gib: UInt64 = 1 << 30
        XCTAssertNil(MemoryTier.unsupported.minimumMemoryGB)
        XCTAssertEqual(MemoryTier.small.minimumMemoryGB, 16)
        XCTAssertEqual(MemoryTier.medium.minimumMemoryGB, 24)
        XCTAssertEqual(MemoryTier.large.minimumMemoryGB, 48)
        XCTAssertEqual(MemoryTier.xlarge.minimumMemoryGB, 64)
        for tier in MemoryTier.allCases {
            guard let minimum = tier.minimumMemoryGB else { continue }
            XCTAssertEqual(MemoryTier.tier(forPhysicalMemory: UInt64(minimum) * gib), tier)
            XCTAssertLessThan(MemoryTier.tier(forPhysicalMemory: UInt64(minimum) * gib - 1), tier)
        }
    }

    // MARK: - Selection among installed models

    func testSelectionUsesOnlyInstalledModels() throws {
        let sel = try ModelSelector.select(style: .standard, task: .create, tier: .xlarge, catalog: catalog,
                                           installed: [fourBit, eightBit])
        XCTAssertEqual(sel.preferred.id, eightBit)
        XCTAssertEqual(sel.fallbacks.map(\.id), [fourBit])
        XCTAssertEqual(sel.maxSide, 2048, "the work size still follows the tier")
    }

    func testABiggerInstalledModelComesLast() throws {
        let sel = try ModelSelector.select(style: .standard, task: .create, tier: .small, catalog: catalog,
                                           installed: [eightBit, bf16])
        XCTAssertEqual(sel.preferred.id, eightBit)
        XCTAssertEqual(sel.fallbacks.map(\.id), [bf16])
    }

    func testNoInstalledModelIsNotInstalled() {
        XCTAssertThrowsError(try ModelSelector.select(style: .standard, task: .replace, tier: .medium, catalog: catalog,
                                                      installed: [])) {
            XCTAssertEqual($0 as? SelectionError, .notInstalled(.replace))
        }
    }
}
