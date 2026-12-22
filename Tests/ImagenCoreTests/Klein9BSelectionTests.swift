import XCTest
@testable import ImagenCore

/// Klein 9B in model selection, Settings → Models and the studio's availability: preferred over 4B on a tier that lists
/// it once it is installed; never the recommended download (it needs an account). The tiers that list it follow from
/// its peaks: the smallest tier whose memory covers its full-size Generate Image peak plus the guard's headroom.
final class Klein9BSelectionTests: XCTestCase {
    let q4 = "flux2-klein-4b-q4", q8 = "flux2-klein-4b-q8", bf16 = "flux2-klein-4b-bf16" // swiftlint:disable:this identifier_name
    let nineB = "flux2-klein-9b-q8"
    let gib: UInt64 = 1 << 30
    var all: Set<String> { [q4, q8, bf16, nineB] }
    var variant: ModelVariant { ModelCatalog.bundled.variant(id: nineB)! }

    func select(_ tier: MemoryTier, installed: Set<String>?, task: ImageTask = .create) throws -> [String] {
        let selection = try ModelSelector.select(style: .standard, task: task, tier: tier, catalog: .bundled,
                                                 installed: installed)
        return [selection.preferred.id] + selection.fallbacks.map(\.id)
    }

    /// Recommended, and listed, from Large: Generate Image at 1024 needs 21.3 + 3.2 GB of Medium's 25.8 GB, which leaves
    /// less than the observed run-to-run spread (2.6 GB) to spare. On Large every kind fits at its full size with the
    /// headroom and the spread to spare.
    func testTheRecommendedTierFollowsTheFullSizePeaks() {
        XCTAssertEqual(WorkSizes.recommendedTier(for: variant), .large)
        XCTAssertEqual(WorkSizes.spreadMarginBytes, 43_902_290_800 - 41_294_613_408, "9B create 2048, run 2 − run 1")
        var unmeasured = variant
        unmeasured.peaks = []
        XCTAssertNil(WorkSizes.recommendedTier(for: unmeasured))
    }

    /// Every kind the model has peaks for must fit at the tier's full size, not only Generate Image: an Edit by
    /// instruction too large at Large's 1024 moves the model to Extra large (edits at 1536 there, which fit).
    func testEveryWorkKindMustFitAtTheFullSize() throws {
        var heavyEdit = variant
        heavyEdit.peaks = heavyEdit.peaks.map {
            $0.kind == .instruct && $0.side == 1024 ? PeakMemory(kind: .instruct, side: 1024, bytes: 50_000_000_000) : $0
        }
        XCTAssertEqual(WorkSizes.recommendedTier(for: heavyEdit), .xlarge)
        XCTAssertEqual(WorkSizes.largerModelIDs(tier: .large, catalog: try ModelCatalog(
            components: ModelCatalog.bundled.components,
            variants: ModelCatalog.bundled.variants.map { $0.id == nineB ? heavyEdit : $0 })), [])
    }

    /// The 4B rows keep the ladder's tiers: the margin applies only to models outside it.
    func testThe4BRowsKeepTheirTiers() {
        for (id, tier) in [(q4, MemoryTier.small), (q8, .medium), (bf16, .large)] {
            let fourB = ModelCatalog.bundled.variant(id: id)!
            XCTAssertEqual(WorkSizes.recommendedTier(for: fourB), tier, id)
        }
    }

    func testTheTiersThatList9B() {
        let catalog = ModelCatalog.bundled
        XCTAssertEqual(WorkSizes.largerModelIDs(tier: .unsupported, catalog: catalog), [])
        XCTAssertEqual(WorkSizes.largerModelIDs(tier: .small, catalog: catalog), [])
        XCTAssertEqual(WorkSizes.largerModelIDs(tier: .medium, catalog: catalog), [], "listed only where recommended")
        XCTAssertEqual(WorkSizes.largerModelIDs(tier: .large, catalog: catalog), [nineB])
        XCTAssertEqual(WorkSizes.largerModelIDs(tier: .xlarge, catalog: catalog), [nineB])
    }

    func testInstalled9BIsPreferredOnATierThatListsIt() throws {
        XCTAssertEqual(try select(.large, installed: all), [nineB, bf16, q8, q4])
        XCTAssertEqual(try select(.xlarge, installed: all), [nineB, bf16, q8, q4])
        XCTAssertEqual(try select(.large, installed: [q8, nineB]), [nineB, q8])
        for task in ImageTask.allCases where task.engine == .flux2 {
            XCTAssertEqual(try select(.large, installed: all, task: task).first, nineB, "\(task)")
        }
    }

    /// A tier that doesn't list 9B keeps the 4B order; an installed 9B comes last, for the memory guard to judge, as a
    /// larger 4B does.
    func testOtherwiseTheOrderIsUnchanged() throws {
        XCTAssertEqual(try select(.small, installed: all), [q4, q8, bf16, nineB])
        XCTAssertEqual(try select(.medium, installed: all), [q8, q4, bf16, nineB])
        XCTAssertEqual(try select(.medium, installed: [nineB]), [nineB])
        XCTAssertEqual(try select(.large, installed: [q4, q8, bf16]), [bf16, q8, q4])
    }

    /// Without the installed models (the recommended download, banners, notes) 9B is never picked.
    func testTheRecommendedModelStays4B() throws {
        XCTAssertEqual(try select(.medium, installed: nil), [q8, q4])
        XCTAssertEqual(try select(.xlarge, installed: nil), [bf16, q8, q4])
        XCTAssertEqual(WorkSizes.preferredVariantID(tier: .xlarge), bf16)
    }

    func testFeaturesUse9BWhenInstalledAndOtherwiseRecommend4B() {
        XCTAssertEqual(FeatureAvailability.of(.generate, tier: .large, installed: all, catalog: .bundled),
                       .available(variant))
        guard case let .unavailable(.noModel(recommended)) = FeatureAvailability.of(.generate, tier: .large, installed: [],
                                                                                   catalog: .bundled) else {
            return XCTFail("expected no model")
        }
        XCTAssertEqual(recommended.id, bf16)
    }

    func testSettingsRowFor9B() throws {
        let store = ModelStore(root: URL(fileURLWithPath: "/nonexistent-imagen"))
        let medium = ModelTable.rows(catalog: .bundled, store: store, physicalMemory: 36 * gib, tier: .medium, downloads: [:])
        let row = try XCTUnwrap(medium.first { $0.id == nineB })
        XCTAssertEqual(row.id, nineB)
        XCTAssertEqual(row.badges, [.needsMoreMemory, .needsAccount], "recommended (and listed) from 48 GB")
        XCTAssertEqual(row.recommendedMemoryText, "48 GB")
        XCTAssertEqual(row.action, .needsAccount)
        XCTAssertEqual(medium.map(\.memoryNote), Array(repeating: nil, count: 9),
                       "all measured: 9B, the upscaler, the three segmenters and LaMa too")
        XCTAssertEqual(medium.first { $0.badges.contains(.recommended) }?.id, q8)
        let large = ModelTable.rows(catalog: .bundled, store: store, physicalMemory: 48 * gib, tier: .large, downloads: [:])
        XCTAssertEqual(large.first { $0.id == nineB }?.badges, [.needsAccount], "enough memory: no warning")
    }

    @MainActor func testTheMemoryWarningNamesTheTierThatLists9B() {
        XCTAssertTrue(StudioState.moreMemoryWarning(variant, physicalMemory: 36 * gib)
            .contains("meant for Macs with 48 GB"))
    }

    /// Every (kind, side) the guard can reach with 9B on a tier where it is used has a peak.
    func testEveryReachableSizeOf9BHasAPeak() throws {
        let ladder = [2048, 1536, 1024, 768, 512]
        for tier in MemoryTier.allCases where tier != .unsupported {
            for kind in WorkKind.allCases where kind != .reference {
                for style in Style.allCases {
                    let maxSide = try XCTUnwrap(WorkSizes.maxSide(tier: tier, kind: kind, style: style))
                    for side in ladder where side <= maxSide {
                        XCTAssertNoThrow(try variant.requirePeak(kind: kind, side: side), "\(tier) \(kind) \(side)")
                    }
                }
            }
        }
    }

    /// The model's files sparse on disk (no real bytes): removing the only installed 9B frees its whole download, and
    /// with a 4B model installed the shared VAE stays.
    func testRemovingThe9BFreesItsFiles() throws {
        let root = try DownloadFixtures.temporaryRoot(self)
        let store = ModelStore(root: root)
        let catalog = ModelCatalog.bundled
        for component in catalog.components(of: variant) { try Self.installSparse(component, in: store) }
        XCTAssertTrue(store.isInstalled(variant, in: catalog))
        let rows = ModelTable.rows(catalog: catalog, store: store, physicalMemory: 64 * gib, tier: .xlarge, downloads: [:],
                                   signedIn: true)
        XCTAssertEqual(rows.first { $0.id == nineB }?.action, .remove(freedBytes: 27_042_645_686))

        let fourB = try XCTUnwrap(catalog.variant(id: bf16))
        for component in catalog.components(of: fourB) { try Self.installSparse(component, in: store) }
        XCTAssertEqual(store.freedSize(variant, in: catalog), 27_042_645_686 - 168_121_699, "the VAE is shared")

        try store.delete(variant, in: catalog)
        XCTAssertFalse(store.isInstalled(variant, in: catalog))
        XCTAssertTrue(store.isInstalled(fourB, in: catalog))
        let transformer = try XCTUnwrap(catalog.components.first { $0.id == "transformer-9b-bf16" })
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory(for: transformer).path))
    }

    static func installSparse(_ component: ModelComponent, in store: ModelStore) throws {
        let directory = store.directory(for: component)
        for file in component.files {
            let url = directory.appendingPathComponent(file.installRelativePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(file.size))
            try handle.close()
        }
        try store.writeVerifiedMarker(for: component)
    }
}
