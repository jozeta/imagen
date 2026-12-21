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
        let expected: [MemoryTier: (String, Int)] = [.small: (small4, 768), .medium: (medium8, 1024), .large: (bf16, 1024)]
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
        XCTAssertEqual(try select(.photo, .create, .medium, catalog: noQ8).preferred.id, small4)
        XCTAssertEqual(try select(.photo, .create, .large, catalog: noQ8).fallbacks.map(\.id), [small4])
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
                    XCTAssertGreaterThanOrEqual(sel.maxSide, 768)
                }
            }
        }
    }
}
