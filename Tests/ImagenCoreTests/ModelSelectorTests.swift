import XCTest
@testable import ImagenCore

final class ModelSelectorTests: XCTestCase {
    let small4 = "flux2-klein-4b-q4", medium8 = "flux2-klein-4b-q8", bf16 = "flux2-klein-4b-bf16"
    let supported: [MemoryTier] = [.small, .medium, .large, .xlarge]

    func select(_ profile: Profile, _ task: ImageTask, _ tier: MemoryTier,
                catalog: ModelCatalog = .bundled) throws -> Selection {
        try ModelSelector.select(profile: profile, task: task, tier: tier, catalog: catalog)
    }

    func testPhotoOnLarge() throws {
        let sel = try select(.photo, .create, .large)
        XCTAssertEqual(sel.preferred.id, bf16)
        XCTAssertEqual(sel.fallbacks.map(\.id), [medium8, small4])
        XCTAssertEqual(sel.maxSide, 1536)
        XCTAssertEqual(sel.kind, .create)
    }

    func testXLargeSizes() throws {
        for profile in Profile.allCases where profile != .text {
            XCTAssertEqual(try select(profile, .create, .xlarge).maxSide, 2048)
        }
        XCTAssertEqual(try select(.text, .create, .xlarge).maxSide, 1024)
        XCTAssertEqual(try select(.photo, .replace, .xlarge).maxSide, 1536)
        XCTAssertEqual(try select(.photo, .remove, .xlarge).maxSide, 1536)
        XCTAssertEqual(try select(.photo, .instruct, .xlarge).maxSide, 1536)
        for task in ImageTask.allCases { XCTAssertEqual(try select(.photo, task, .xlarge).preferred.id, bf16) }
    }

    func testSmallIsQ4At768() throws {
        for profile in Profile.allCases {
            for task in ImageTask.allCases {
                let sel = try select(profile, task, .small)
                XCTAssertEqual(sel.preferred.id, small4)
                XCTAssertEqual(sel.maxSide, 768)
                XCTAssertTrue(sel.fallbacks.isEmpty)
            }
        }
    }

    func testReplaceAndRemoveUseKleinOnEveryTier() throws {
        let expected: [MemoryTier: (String, Int)] = [.small: (small4, 768), .medium: (medium8, 1024),
                                                     .large: (bf16, 1024), .xlarge: (bf16, 1536)]
        for (tier, (id, side)) in expected {
            for task in [ImageTask.replace, .remove] {
                let sel = try select(.photo, task, tier)
                XCTAssertEqual(sel.preferred.id, id)
                XCTAssertEqual(sel.maxSide, side)
                XCTAssertEqual(sel.kind, .replace)
            }
        }
    }

    func testUnsupportedMacThrows() {
        XCTAssertThrowsError(try select(.photo, .create, .unsupported)) {
            XCTAssertEqual($0 as? SelectionError, .unsupportedMac)
        }
    }

    func testMissingVariantsSkipped() throws {
        let noQ8 = try ModelCatalog(variants: ModelCatalog.bundled.variants.filter { $0.id != medium8 })
        let medium = try select(.photo, .create, .medium, catalog: noQ8)
        XCTAssertEqual(medium.preferred.id, small4)
        XCTAssertEqual(medium.fallbacks.map(\.id), [])
        let large = try select(.photo, .create, .large, catalog: noQ8)
        XCTAssertEqual(large.preferred.id, bf16)
        XCTAssertEqual(large.fallbacks.map(\.id), [small4])
    }

    func testNoCapableVariantMeansFeatureUnavailable() throws {
        var variants = ModelCatalog.bundled.variants
        for index in variants.indices { variants[index].tasks.remove(.instruct) }
        let catalog = try ModelCatalog(variants: variants)
        XCTAssertThrowsError(try select(.photo, .instruct, .large, catalog: catalog)) {
            XCTAssertEqual($0 as? SelectionError, .featureUnavailable(.instruct))
        }
        XCTAssertNoThrow(try select(.photo, .create, .large, catalog: catalog))
        let empty = try ModelCatalog(variants: [])
        XCTAssertThrowsError(try select(.photo, .create, .small, catalog: empty)) {
            XCTAssertEqual($0 as? SelectionError, .featureUnavailable(.create))
        }
    }

    func testEveryProfileTaskTierResolvesWithBundledCatalog() throws {
        for profile in Profile.allCases {
            for task in ImageTask.allCases {
                for tier in supported {
                    let sel = try select(profile, task, tier)
                    XCTAssertEqual(sel.kind, task.workKind)
                    XCTAssertEqual(sel.maxSide, Self.specSide(tier, task, profile))
                }
            }
        }
    }

    /// The Global Constraints table, hardcoded.
    static func specSide(_ tier: MemoryTier, _ task: ImageTask, _ profile: Profile) -> Int {
        switch tier {
        case .unsupported: return 0
        case .small: return 768
        case .medium: return 1024
        case .large: return task == .create && profile != .text ? 1536 : 1024
        case .xlarge:
            switch task {
            case .create: return profile == .text ? 1024 : 2048
            case .replace, .remove, .instruct: return 1536
            }
        }
    }

    func testWorkSizesMatchTheSpecTable() throws {
        for tier in supported {
            for task in ImageTask.allCases {
                for profile in Profile.allCases {
                    let expected = Self.specSide(tier, task, profile)
                    XCTAssertEqual(try select(profile, task, tier).maxSide, expected, "\(tier) \(task) \(profile)")
                    XCTAssertEqual(WorkSizes.maxSide(tier: tier, kind: task.workKind, profile: profile), expected)
                }
            }
        }
        // Spot checks written out literally, so a typo in the helper above can't hide a wrong table.
        XCTAssertEqual(try select(.text, .create, .large).maxSide, 1024)
        XCTAssertEqual(try select(.cartoon, .create, .large).maxSide, 1536)
        XCTAssertEqual(try select(.art, .instruct, .large).maxSide, 1024)
        XCTAssertEqual(try select(.mangaAnime, .create, .xlarge).maxSide, 2048)
        XCTAssertEqual(try select(.photo, .remove, .xlarge).maxSide, 1536)
        XCTAssertEqual(try select(.photo, .create, .medium).maxSide, 1024)
    }

    func testVariantsAndFallbacksPerTier() throws {
        let expected: [MemoryTier: (preferred: String, fallbacks: [String])] = [
            .small: (small4, []), .medium: (medium8, [small4]),
            .large: (bf16, [medium8, small4]), .xlarge: (bf16, [medium8, small4]),
        ]
        for (tier, want) in expected {
            let sel = try select(.photo, .create, tier)
            XCTAssertEqual(sel.preferred.id, want.preferred, "\(tier)")
            XCTAssertEqual(sel.fallbacks.map(\.id), want.fallbacks, "\(tier)")
        }
    }
}
