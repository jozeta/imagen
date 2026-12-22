import XCTest
@testable import ImagenCore

/// Settings → Models: one row per model with what it does, its size, the memory it is meant for, badges and action.
final class ModelTableTests: XCTestCase {
    let gib: UInt64 = 1 << 30

    func rows(_ fixture: Fixture, memory: UInt64, tier: MemoryTier? = nil,
              downloads: [String: Double] = [:]) -> [ModelRow] {
        ModelTable.rows(catalog: fixture.catalog, store: fixture.store, physicalMemory: memory,
                        tier: tier ?? .tier(forPhysicalMemory: memory), downloads: downloads)
    }

    func testOneRowPerModelWithItsFeaturesAndMemory() throws {
        let rows = rows(try makeFixture(), memory: 36 * gib)
        XCTAssertEqual(rows.map(\.id), JobRunnerTests.variantIDs)
        for row in rows {
            XCTAssertEqual(row.features, AppFeature.flux)
            XCTAssertEqual(row.usedFor, "Making and editing images")
            XCTAssertEqual(row.featuresText, "Generate Image, Replace, Remove, Edit by instruction, Extend, Improve prompt")
        }
        XCTAssertEqual(rows.map(\.recommendedTier), [.small, .medium, .large])
        XCTAssertEqual(rows.map(\.recommendedMemoryText), ["16 GB", "24 GB", "48 GB"])
    }

    func testBadgesOnAMediumMac() throws {
        let rows = rows(try makeFixture(), memory: 36 * gib)
        XCTAssertEqual(rows.map(\.badges), [[], [.recommended], [.needsMoreMemory]])
    }

    func testTheRecommendedBadgeFollowsTheChosenTier() throws {
        let rows = rows(try makeFixture(), memory: 36 * gib, tier: .small)
        XCTAssertEqual(rows.map(\.badges), [[.recommended], [], [.needsMoreMemory]])
    }

    func testABigMacNeedsNoMoreMemory() throws {
        let rows = rows(try makeFixture(), memory: 64 * gib)
        XCTAssertEqual(rows.map(\.badges), [[], [], [.recommended]])
    }

    func testActionsFollowWhatIsInstalledAndDownloading() throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let rows = rows(fixture, memory: 36 * gib, downloads: ["flux2-klein-4b-bf16": 0.25])
        let size = { (index: Int) in Int64(fixture.contents["weights-\(index).bin"]!.count) }
        XCTAssertEqual(rows.map(\.action), [.download(bytes: size(0)), .remove(freedBytes: size(1)), .downloading(0.25)])
        XCTAssertEqual(rows.map(\.totalBytes), [size(0), size(1), size(2)])
    }

    /// Files in place but not checked (a cancelled check): Check, not Download.
    func testAModelWithUncheckedFilesOffersACheck() throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture, unchecked: true)
        let rows = rows(fixture, memory: 36 * gib)
        XCTAssertEqual(rows.map(\.action), [.download(bytes: Int64(fixture.contents["weights-0.bin"]!.count)), .check,
                                             .download(bytes: Int64(fixture.contents["weights-2.bin"]!.count))])
        XCTAssertNil(rows[1].sizeDetail)
    }

    func testSizesCountSharedPartsOnce() throws {
        // Two models sharing one part: the second needs only its own part once the first is installed, and removing
        // the first frees only its own part.
        let root = try DownloadFixtures.temporaryRoot(self)
        let shared = DownloadFixtures.bytes(100, seed: 1), own = DownloadFixtures.bytes(40, seed: 2),
            other = DownloadFixtures.bytes(60, seed: 3)
        let components = [
            DownloadFixtures.component("shared", installPath: "shared", files: [DownloadFixtures.file("s.bin", content: shared)]),
            DownloadFixtures.component("own", installPath: "own", files: [DownloadFixtures.file("o.bin", content: own)]),
            DownloadFixtures.component("other", installPath: "other", files: [DownloadFixtures.file("x.bin", content: other)]),
        ]
        let catalog = try ModelCatalog(components: components, variants: [
            DownloadFixtures.variant("flux2-klein-4b-q4", components: ["shared", "own"]),
            DownloadFixtures.variant("flux2-klein-4b-q8", components: ["shared", "other"]),
        ])
        let store = ModelStore(root: root)
        try DownloadFixtures.install(components[0], contents: [shared], in: store)
        try DownloadFixtures.install(components[1], contents: [own], in: store)

        let rows = ModelTable.rows(catalog: catalog, store: store, physicalMemory: 36 * gib, tier: .medium, downloads: [:])
        XCTAssertEqual(rows.map(\.action), [.remove(freedBytes: 140), .download(bytes: 60)])
        XCTAssertEqual(rows.map(\.totalBytes), [140, 160])
    }

    func testAModelThatNeedsAnAccountSaysSo() throws {
        let fixture = try makeFixture()
        var variants = fixture.catalog.variants
        variants[2].needsAccount = true
        let catalog = try ModelCatalog(components: fixture.catalog.components, variants: variants)
        let rows = ModelTable.rows(catalog: catalog, store: fixture.store, physicalMemory: 64 * gib, tier: .xlarge,
                                   downloads: [:], signedIn: false)
        XCTAssertEqual(rows[2].action, .needsAccount)
        XCTAssertTrue(rows[2].badges.contains(.needsAccount))
        XCTAssertFalse(rows[1].badges.contains(.needsAccount))

        let signedIn = ModelTable.rows(catalog: catalog, store: fixture.store, physicalMemory: 64 * gib, tier: .xlarge,
                                       downloads: [:], signedIn: true)
        XCTAssertEqual(signedIn[2].action, .download(bytes: catalog.downloadSize(of: variants[2])))
        XCTAssertTrue(signedIn[2].badges.contains(.needsAccount), "the mark stays when signed in")
    }

    func testSizeText() {
        let row = { (action: ModelRow.Action, total: Int64) in
            ModelRow(variant: ModelCatalog.bundled.variants[0], features: AppFeature.allCases, totalBytes: total,
                     recommendedTier: .small, badges: [], action: action)
        }
        XCTAssertEqual(row(.download(bytes: 8_330_000_000), 8_330_000_000).sizeText, "8.3 GB")
        XCTAssertNil(row(.download(bytes: 8_330_000_000), 8_330_000_000).sizeDetail)
        XCTAssertEqual(row(.download(bytes: 4_000_000_000), 8_330_000_000).sizeDetail, "4.0 GB to download")
        XCTAssertNil(row(.remove(freedBytes: 8_330_000_000), 8_330_000_000).sizeDetail)
        XCTAssertEqual(row(.remove(freedBytes: 3_900_000_000), 8_330_000_000).sizeDetail, "Removing frees 3.9 GB")
        XCTAssertNil(row(.downloading(0.5), 8_330_000_000).sizeDetail)
    }

    func testUsedForFollowsTheFeatures() {
        XCTAssertEqual(ModelTable.usedFor([.generate]), "Making images")
        XCTAssertEqual(ModelTable.usedFor([.replace, .instruct]), "Editing images")
        XCTAssertEqual(ModelTable.usedFor([.extend]), "Editing images")
        XCTAssertEqual(ModelTable.usedFor(AppFeature.allCases), "Making and editing images")
        XCTAssertEqual(ModelTable.usedFor([.generate, .improve]), "Making images", "Improve prompt edits no image")
    }

    func testBundledModelSizes() {
        let rows = ModelTable.rows(catalog: .bundled, store: ModelStore(root: URL(fileURLWithPath: "/nonexistent-imagen")),
                                   physicalMemory: 36 * gib, tier: .medium, downloads: [:])
        XCTAssertEqual(rows.map(\.sizeText), ["10.2 GB", "8.3 GB", "12.2 GB", "27.0 GB", "31 MB", "80 MB",
                                                "166 MB", "457 MB", "217 MB"])
        XCTAssertEqual(rows.map(\.variant.displayName),
                       ["FLUX.2 Klein 4B (4-bit)", "FLUX.2 Klein 4B (8-bit)", "FLUX.2 Klein 4B (bf16)",
                        "FLUX.2 Klein 9B", "Real-ESRGAN x4plus", "SAM 2.1 Tiny", "SAM 2.1 Base+",
                        "SAM 2.1 Large", "LaMa"])
    }
}
