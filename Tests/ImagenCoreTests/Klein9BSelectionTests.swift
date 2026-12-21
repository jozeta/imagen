import XCTest
@testable import ImagenCore

/// Klein 9B in model selection, Settings → Models and the studio's availability: preferred over 4B on a tier that lists
/// it once it is installed; never the recommended download (it needs an account).
final class Klein9BSelectionTests: XCTestCase {
    let q4 = "flux2-klein-4b-q4", q8 = "flux2-klein-4b-q8", bf16 = "flux2-klein-4b-bf16" // swiftlint:disable:this identifier_name
    let nine8 = "flux2-klein-9b-q8", nine16 = "flux2-klein-9b-bf16"
    let gib: UInt64 = 1 << 30
    var all: Set<String> { [q4, q8, bf16, nine8, nine16] }

    func select(_ tier: MemoryTier, installed: Set<String>?, task: ImageTask = .create) throws -> [String] {
        let selection = try ModelSelector.select(style: .standard, task: task, tier: tier, catalog: .bundled,
                                                 installed: installed)
        return [selection.preferred.id] + selection.fallbacks.map(\.id)
    }

    func testTheTiersThatList9B() {
        XCTAssertEqual(WorkSizes.largerModelIDs(tier: .unsupported), [])
        XCTAssertEqual(WorkSizes.largerModelIDs(tier: .small), [])
        XCTAssertEqual(WorkSizes.largerModelIDs(tier: .medium), [nine8])
        XCTAssertEqual(WorkSizes.largerModelIDs(tier: .large), [nine16, nine8])
        XCTAssertEqual(WorkSizes.largerModelIDs(tier: .xlarge), [nine16, nine8])
    }

    func testInstalled9BIsPreferredOnATierThatListsIt() throws {
        XCTAssertEqual(try select(.medium, installed: all), [nine8, q8, q4, bf16, nine16])
        XCTAssertEqual(try select(.large, installed: all), [nine16, nine8, bf16, q8, q4])
        XCTAssertEqual(try select(.xlarge, installed: all), [nine16, nine8, bf16, q8, q4])
        XCTAssertEqual(try select(.large, installed: [q8, nine8]), [nine8, q8])
        for task in ImageTask.allCases {
            XCTAssertEqual(try select(.large, installed: all, task: task).first, nine16, "\(task)")
        }
    }

    /// A tier that doesn't list a 9B variant keeps the 4B order; an installed 9B comes last, for the memory guard to
    /// judge, as a larger 4B does.
    func testOtherwiseTheOrderIsUnchanged() throws {
        XCTAssertEqual(try select(.small, installed: all), [q4, q8, bf16, nine8, nine16])
        XCTAssertEqual(try select(.medium, installed: [q4, q8, nine16]), [q8, q4, nine16])
        XCTAssertEqual(try select(.small, installed: [nine8]), [nine8])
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
                       .available(ModelCatalog.bundled.variant(id: nine16)!))
        guard case let .unavailable(.noModel(recommended)) = FeatureAvailability.of(.generate, tier: .large, installed: [],
                                                                                   catalog: .bundled) else {
            return XCTFail("expected no model")
        }
        XCTAssertEqual(recommended.id, bf16)
    }

    func testRecommendedMemoryOf9B() {
        XCTAssertEqual(WorkSizes.recommendedTier(forVariantID: nine8), .medium)
        XCTAssertEqual(WorkSizes.recommendedTier(forVariantID: nine16), .large)
        XCTAssertEqual(WorkSizes.recommendedTier(forVariantID: q4), .small)
    }

    func testSettingsRowsFor9B() {
        let rows = ModelTable.rows(catalog: .bundled, store: ModelStore(root: URL(fileURLWithPath: "/nonexistent-imagen")),
                                   physicalMemory: 36 * gib, tier: .medium, downloads: [:])
        let nine = rows.filter { $0.variant.family == .klein9B }
        XCTAssertEqual(nine.map(\.id), [nine8, nine16])
        XCTAssertEqual(nine.map(\.badges), [[.needsAccount], [.needsMoreMemory, .needsAccount]])
        XCTAssertEqual(nine.map(\.recommendedMemoryText), ["24 GB", "48 GB"])
        XCTAssertEqual(nine.map(\.action), [.needsAccount, .needsAccount])
        XCTAssertEqual(nine.map(\.memoryNote), ["Memory use estimated", "Memory use estimated"])
        XCTAssertEqual(rows.filter { $0.variant.family == .klein4B }.map(\.memoryNote), [nil, nil, nil])
        XCTAssertEqual(rows.first { $0.badges.contains(.recommended) }?.id, q8)
    }

    @MainActor func testTheMemoryWarningNamesTheTierThatLists9B() {
        XCTAssertTrue(StudioState.moreMemoryWarning(ModelCatalog.bundled.variant(id: nine16)!, physicalMemory: 36 * gib)
            .contains("meant for Macs with 48 GB"))
    }

    /// Every (9B variant, kind, side) the guard can reach on a tier where it is used has a peak.
    func testEveryReachableSizeOf9BHasAPeak() throws {
        let ladder = [2048, 1536, 1024, 768, 512]
        for tier in MemoryTier.allCases {
            for id in WorkSizes.largerModelIDs(tier: tier) {
                let variant = try XCTUnwrap(ModelCatalog.bundled.variant(id: id))
                for kind in WorkKind.allCases where kind != .reference {
                    for style in Style.allCases {
                        let maxSide = try XCTUnwrap(WorkSizes.maxSide(tier: tier, kind: kind, style: style))
                        for side in ladder where side <= maxSide {
                            XCTAssertNoThrow(try variant.requirePeak(kind: kind, side: side), "\(id) \(kind) \(side)")
                        }
                    }
                }
            }
        }
    }
}
