import XCTest
@testable import ImagenCore

/// Settings → Models in groups by what a model is used for, each sorted by recommended memory, smallest first.
final class ModelTableGroupsTests: XCTestCase {
    private func groups(adultContent: Bool) -> [ModelTable.Group] {
        let rows = ModelTable.rows(catalog: .bundled, store: ModelStore(root: URL(fileURLWithPath: "/nonexistent-imagen")),
                                   physicalMemory: 64 << 30, tier: .xlarge, downloads: [:], adultContent: adultContent)
        return ModelTable.groups(rows)
    }

    func testGroupsFollowWhatTheModelsAreUsedFor() {
        XCTAssertEqual(groups(adultContent: true).map(\.title),
                       ["Making and editing images", "Making images", "Editing images"])
        XCTAssertEqual(groups(adultContent: false).map(\.title), ["Making and editing images", "Editing images"])
    }

    func testEachGroupStartsWithTheSmallestMemory() {
        for group in groups(adultContent: true) {
            let tiers = group.rows.map { $0.recommendedTier ?? .xlarge }
            XCTAssertEqual(tiers, tiers.sorted(), group.title)
            XCTAssertEqual(group.rows.map(\.usedFor), Array(repeating: group.title, count: group.rows.count))
        }
        let first = groups(adultContent: true)[0].rows.map(\.id)
        XCTAssertEqual(first.first, "flux2-klein-4b-q4", "the 16 GB model leads")
    }

    /// Same memory: the smaller download first, then by name, so the order never shuffles.
    func testTiesGoBySizeThenName() {
        for group in groups(adultContent: true) {
            for (left, right) in zip(group.rows, group.rows.dropFirst()) where left.recommendedTier == right.recommendedTier {
                XCTAssertTrue(left.totalBytes < right.totalBytes
                              || left.totalBytes == right.totalBytes && left.variant.displayName <= right.variant.displayName,
                              "\(left.id) before \(right.id)")
            }
        }
    }
}
