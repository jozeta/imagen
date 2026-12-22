import Foundation
import XCTest
@testable import ImagenCore

@MainActor
final class SettingsTests: XCTestCase {
    private var suiteNames: [ObjectIdentifier: String] = [:]

    private func defaults() -> UserDefaults {
        let suite = TestDefaults.make("imagen-settings-tests", for: self)
        suiteNames[ObjectIdentifier(suite.defaults)] = suite.name
        return suite.defaults
    }

    /// Settings over `store`, reading saved-only values (the earlier tier) from the store's own domain.
    private func settings(_ store: UserDefaults) -> AppSettings {
        AppSettings(defaults: store, savedDomain: suiteNames[ObjectIdentifier(store)]!)
    }

    private func folder(_ name: String = "folder") throws -> URL {
        let url = try DownloadFixtures.temporaryRoot(self).appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Stored settings

    func testSettingsDefaults() {
        let settings = AppSettings(defaults: defaults())
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        XCTAssertEqual(settings.outputFolder.standardizedFileURL,
                       pictures.appendingPathComponent("imagen", isDirectory: true).standardizedFileURL)
        XCTAssertEqual(settings.modelFolder.standardizedFileURL, ModelStore.defaultRoot.standardizedFileURL)
        XCTAssertEqual(settings.appearance, .dark)
    }

    func testSettingsRoundTrip() throws {
        let store = defaults()
        var settings = AppSettings(defaults: store)
        let output = try folder("out")
        let models = try folder("models")
        settings.outputFolder = output
        settings.modelFolder = models
        settings.appearance = .light
        settings.chosenTier = .xlarge

        let reread = AppSettings(defaults: store)
        XCTAssertEqual(reread.outputFolder.path, output.path)
        XCTAssertEqual(reread.modelFolder.path, models.path)
        XCTAssertEqual(reread.appearance, .light)
        XCTAssertEqual(reread.chosenTier, .xlarge)

        settings.chosenTier = nil
        XCTAssertNil(AppSettings(defaults: store).chosenTier)
    }

    func testTierDefaultsToAutomatic() {
        XCTAssertNil(AppSettings(defaults: defaults()).chosenTier)
    }

    func testUnknownStoredValuesFallBackToDefaults() {
        let store = defaults()
        store.set("purple", forKey: "appearance")
        store.set("huge", forKey: "tier")
        store.set("", forKey: "outputFolder")
        let settings = AppSettings(defaults: store)
        XCTAssertEqual(settings.appearance, .dark)
        XCTAssertNil(settings.chosenTier)
        XCTAssertEqual(settings.outputFolder, AppSettings.defaultOutputFolder)
    }

    func testUnsupportedIsNeverAChosenTier() {
        let store = defaults()
        store.set("unsupported", forKey: "tier")
        XCTAssertNil(AppSettings(defaults: store).chosenTier)
    }

    func testAnEarlierForcedTierIsReadOnceAndRemoved() {
        let store = defaults()
        store.set("small", forKey: "forcedTier")
        XCTAssertEqual(settings(store).chosenTier, .small)
        XCTAssertEqual(store.string(forKey: "tier"), "small")
        XCTAssertNil(store.object(forKey: "forcedTier"), "the old key is gone")

        var chosen = settings(store)
        chosen.chosenTier = nil
        XCTAssertNil(settings(store).chosenTier, "the old value doesn't come back")
    }

    func testTheNewKeyWinsOverAnEarlierForcedTier() {
        let store = defaults()
        store.set("large", forKey: "tier")
        store.set("small", forKey: "forcedTier")
        XCTAssertEqual(settings(store).chosenTier, .large)
        XCTAssertNil(store.object(forKey: "forcedTier"))
    }

    func testAnUnreadableForcedTierIsDroppedWithoutBecomingTheTier() {
        let store = defaults()
        store.set("unsupported", forKey: "forcedTier")
        XCTAssertNil(settings(store).chosenTier)
        XCTAssertNil(store.object(forKey: "forcedTier"))
        XCTAssertNil(store.object(forKey: "tier"))
    }

    /// A `-forcedTier large` launch argument (or any value not saved in the app's own domain) is never saved as the tier.
    func testAForcedTierThatIsNotSavedIsIgnored() {
        let store = defaults()
        // The registration domain is process-wide: put it back so other tests don't see the value.
        let registration = UserDefaults.registrationDomain
        let registered = UserDefaults.standard.volatileDomain(forName: registration)
        addTeardownBlock { UserDefaults.standard.setVolatileDomain(registered, forName: registration) }
        store.register(defaults: ["forcedTier": "large"])
        XCTAssertEqual(store.string(forKey: "forcedTier"), "large", "visible through the defaults, like an argument")
        XCTAssertNil(settings(store).chosenTier)
        XCTAssertNil(store.object(forKey: "tier"), "nothing saved")
    }

    func testTierChoicesAreAutomaticAndEveryTier() {
        XCTAssertEqual(AppSettings.tierChoices, [nil, .small, .medium, .large, .xlarge])
        XCTAssertEqual(StudioState.tierChoiceName(nil, physical: .xlarge), "Automatic (Extra large)")
        XCTAssertEqual(StudioState.tierChoiceName(nil, physical: .medium), "Automatic (Medium)")
        XCTAssertEqual(StudioState.tierChoiceName(nil, physical: .unsupported), "Automatic (not supported)")
        XCTAssertEqual(StudioState.tierChoiceName(.large, physical: .xlarge), "Large (48–63 GB)")
        for physical in MemoryTier.allCases {
            XCTAssertEqual(StudioState.tierChoiceName(.small, physical: physical), "Small (16–23 GB)")
            XCTAssertEqual(StudioState.tierChoiceName(.medium, physical: physical), "Medium (24–47 GB)")
            XCTAssertEqual(StudioState.tierChoiceName(.large, physical: physical), "Large (48–63 GB)")
            XCTAssertEqual(StudioState.tierChoiceName(.xlarge, physical: physical), "Extra large (64 GB or more)")
        }
    }

    func testTheWarningShowsOnlyAboveTheDetectedTier() {
        let warning = "This Mac may not have enough memory for this tier. imagen will make images smaller or stop if "
            + "memory runs short."
        for physical in MemoryTier.allCases {
            XCTAssertNil(StudioState.tierWarning(chosen: nil, physical: physical))
            for chosen in [MemoryTier.small, .medium, .large, .xlarge] {
                XCTAssertEqual(StudioState.tierWarning(chosen: chosen, physical: physical),
                               physical != .unsupported && chosen > physical ? warning : nil,
                               "\(physical) \(chosen)")
            }
        }
    }

    // MARK: - Folder checks

    func testAChosenFolderMustBeAWritableDirectory() throws {
        let good = try folder()
        XCTAssertTrue(AppSettings.isWritableFolder(good))

        let file = good.appendingPathComponent("file.txt")
        try Data([1]).write(to: file)
        XCTAssertFalse(AppSettings.isWritableFolder(file), "a file is not a folder")
        XCTAssertFalse(AppSettings.isWritableFolder(good.appendingPathComponent("missing")))

        let locked = try folder("locked")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        XCTAssertFalse(AppSettings.isWritableFolder(locked), "a read-only folder can't take images or models")
    }

    func testModelFolderPrecedence() throws {
        var settings = AppSettings(defaults: defaults())
        XCTAssertEqual(AppSettings.modelRoot(environment: [:], settings: settings), ModelStore.defaultRoot)
        let chosen = try folder("chosen")
        settings.modelFolder = chosen
        XCTAssertEqual(AppSettings.modelRoot(environment: [:], settings: settings).path, chosen.path)
        XCTAssertEqual(AppSettings.modelRoot(environment: ["IMAGEN_MODELS_ROOT": "/private/tmp/env-models"],
                                             settings: settings).path, "/private/tmp/env-models")
        XCTAssertEqual(AppSettings.modelRoot(environment: ["IMAGEN_MODELS_ROOT": ""], settings: settings).path, chosen.path,
                       "an empty variable is not set")
    }

    // MARK: - Text

    func testMemoryLine() {
        let gib: UInt64 = 1 << 30
        XCTAssertEqual(StudioState.memoryLine(physicalMemory: 64 * gib), "This Mac: 64 GB · Extra large")
        XCTAssertEqual(StudioState.memoryLine(physicalMemory: 36 * gib), "This Mac: 36 GB · Medium")
        XCTAssertEqual(StudioState.memoryLine(physicalMemory: 16 * gib - 1), "This Mac: 16 GB · not supported")
        XCTAssertEqual(StudioState.memoryLine(physicalMemory: 8 * gib), "This Mac: 8 GB · not supported")
        XCTAssertEqual(MemoryTier.large.displayName, "Large")
    }

    func testDiskSizeHasOneDecimalAndAPoint() {
        XCTAssertEqual(StudioState.diskSize(7_751_105_712), "7.8 GB")
        XCTAssertEqual(StudioState.diskSize(1_000_000_000), "1.0 GB")
        XCTAssertEqual(StudioState.diskSize(0), "0.0 GB")
        XCTAssertEqual(StudioState.diskSize(30_996_079), "31 MB", "under a gigabyte in whole megabytes")
        XCTAssertEqual(StudioState.diskSize(1_600_000), "2 MB")
        XCTAssertEqual(StudioState.diskSize(999_400_000), "999 MB")
        XCTAssertEqual(StudioState.diskSize(999_600_000), "1.0 GB")
    }

    func testRemoveQuestion() {
        XCTAssertEqual(StudioState.removeQuestion("FLUX.2 Klein 4B (8-bit)", freedBytes: 4_200_000_000),
                       "Remove FLUX.2 Klein 4B (8-bit)? This frees 4.2 GB. Features that need it are turned off until "
                           + "you download it again.")
    }

    func testDownloadWarningForAModelMeantForMoreMemory() {
        let gib: UInt64 = 1 << 30
        let bf16 = ModelCatalog.bundled.variant(id: "flux2-klein-4b-bf16")!
        XCTAssertEqual(StudioState.moreMemoryWarning(bf16, physicalMemory: 36 * gib),
                       "FLUX.2 Klein 4B (bf16) is meant for Macs with 48 GB of memory or more, and this Mac has 36 GB. "
                           + "imagen will make images smaller or stop if memory runs short.")
    }

    // MARK: - Models on disk

    func testInstalledVariantsInCatalogOrder() throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        try install("flux2-klein-4b-q4", in: fixture)
        XCTAssertEqual(fixture.store.installedVariants(in: fixture.catalog).map(\.id),
                       ["flux2-klein-4b-q4", "flux2-klein-4b-bf16"])
    }

    // MARK: - Style

    func testAdultContentDefaultsOff() {
        let stored = defaults()
        var settings = AppSettings(defaults: stored)
        XCTAssertFalse(settings.adultContent)
        settings.adultContent = true
        XCTAssertTrue(AppSettings(defaults: stored).adultContent)
    }

    func testStyleDefaultsToPhotoStandardAndRoundTrips() {
        let store = defaults()
        var settings = AppSettings(defaults: store)
        XCTAssertEqual(settings.style, .standard)
        settings.style = .neonSign
        XCTAssertEqual(AppSettings(defaults: store).style, .neonSign)
        XCTAssertEqual(store.string(forKey: "style"), "neonSign")
    }

    func testTheMaskToolDefaultsToTheBrushAndRoundTrips() {
        let store = defaults()
        var settings = AppSettings(defaults: store)
        XCTAssertEqual(settings.maskTool, .brush)
        settings.maskTool = .select
        XCTAssertEqual(AppSettings(defaults: store).maskTool, .select)
        XCTAssertEqual(store.string(forKey: "maskTool"), "select")
        store.set("lasso", forKey: "maskTool")
        XCTAssertEqual(AppSettings(defaults: store).maskTool, .brush, "a value that can't be read")
    }

    /// The three-profile version stored the last profile and each profile's own last style.
    func testTheEarlierProfileChoiceIsReadOnce() {
        let cases: [([String: String], Style)] = [
            (["profile": "artCartoon", "style.artCartoon": "noirGraphicNovel", "style.photo": "vintageFilm"],
             .noirGraphicNovel),
            (["profile": "photo", "style.photo": "vintageFilm"], .vintageFilm),
            (["profile": "artCartoon"], .cartoon),
            (["profile": "text"], .text),
            (["profile": "purple", "style.photo": "portrait"], .standard),
            (["profile": "artCartoon", "style.artCartoon": "spiderman"], .cartoon),
            (["style": "spiderman"], .standard),
        ]
        for (stored, expected) in cases {
            let store = defaults()
            for (key, value) in stored { store.set(value, forKey: key) }
            XCTAssertEqual(AppSettings(defaults: store).style, expected, "\(stored)")
        }
        let store = defaults()
        store.set("photo", forKey: "profile")
        store.set("portrait", forKey: "style.photo")
        var settings = AppSettings(defaults: store)
        settings.style = .chalkboard
        XCTAssertEqual(AppSettings(defaults: store).style, .chalkboard, "a new choice wins over the earlier one")
    }
}
