import Foundation
import XCTest
@testable import ImagenCore

/// Settings drive the app: the next job uses the chosen output folder, models folder and chosen tier.
@MainActor
final class AppServicesTests: XCTestCase {
    private let gib: UInt64 = 1 << 30

    func makeServices(_ fixture: Fixture, engine: FakeEngine = FakeEngine(), environment: [String: String] = [:],
                      memory: UInt64? = nil, account: HuggingFaceAccount? = nil,
                      segmenter: FakeSegmentEngine = FakeSegmentEngine(),
                      provenanceKeys: ProvenanceKeyStore? = nil,
                      configure: (inout AppSettings) -> Void = { _ in }) -> AppServices {
        var settings = AppSettings(defaults: TestDefaults.make("imagen-services-tests", for: self).defaults)
        settings.outputFolder = fixture.output
        settings.modelFolder = fixture.store.root
        configure(&settings)
        // Downloads never reach the network: `StubProtocol` serves them. The account never touches the Keychain.
        let account = account ?? HuggingFaceAccount(store: InMemoryTokenStore()) { _ in .unreachable }
        return AppServices(catalog: fixture.catalog, settings: settings, environment: environment,
                           memory: FakeProbe(physicalMemory: memory ?? 64 * gib, available: 60 * gib), engine: engine,
                           upscaler: FakeUpscaleEngine(), segmenter: segmenter,
                           history: HistoryStore(file: fixture.historyFile), account: account,
                           provenanceKeys: provenanceKeys) { store, token in
            ModelDownloader(store: store, session: StubProtocol.session(), token: token) { _ in Int64(1) << 40 }
        }
    }

    func folder(_ name: String) throws -> URL {
        let url = try DownloadFixtures.temporaryRoot(self).appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Runs a Create job through the studio and returns the saved file.
    private func create(_ services: AppServices) async throws -> URL? {
        services.studio.prompt = "a red square"
        services.studio.generate()
        try await waitFor({ !services.studio.isRunning }, timeout: .seconds(10))
        guard case let .done(url) = services.studio.phase else {
            XCTFail("job didn't finish: \(services.studio.phase)")
            return nil
        }
        return url
    }

    func testTierFollowsTheChosenTierEvenAboveThisMacs() throws {
        let services = makeServices(try makeFixture(), memory: 36 * gib)
        XCTAssertEqual(services.physicalTier, .medium)
        XCTAssertEqual(services.tier, .medium)
        services.setChosenTier(.small)
        XCTAssertEqual(services.tier, .small)
        services.setChosenTier(.xlarge)
        XCTAssertEqual(services.tier, .xlarge, "higher than detected is allowed")
        XCTAssertEqual(services.settings.chosenTier, .xlarge)
        services.setChosenTier(nil)
        XCTAssertEqual(services.tier, .medium)
        XCTAssertNil(services.settings.chosenTier)
    }

    func testAnUnsupportedMacStaysUnsupported() throws {
        let services = makeServices(try makeFixture(), memory: 8 * gib) { $0.chosenTier = .large }
        XCTAssertEqual(services.tier, .unsupported)
    }

    func testTheNextJobUsesTheChosenTier() async throws {
        let fixture = try makeFixture()
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture) }
        let engine = FakeEngine()
        let services = makeServices(fixture, engine: engine)
        services.setChosenTier(.small)
        _ = try await create(services)
        let requests = await engine.requests
        let request = try XCTUnwrap(requests.last)
        XCTAssertEqual(request.variant.id, "flux2-klein-4b-q4")
        XCTAssertEqual(request.width, 768)
    }

    func testTheNextJobSavesToTheChosenOutputFolder() async throws {
        let fixture = try makeFixture()
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture) }
        let services = makeServices(fixture)
        let chosen = try folder("chosen-output")
        try services.setOutputFolder(chosen)
        XCTAssertEqual(services.settings.outputFolder.path, chosen.path)
        let url = try await create(services)
        XCTAssertEqual(url?.deletingLastPathComponent().standardizedFileURL.path, chosen.standardizedFileURL.path)
    }

    func testAFolderThatIsNotWritableIsRefused() throws {
        let fixture = try makeFixture()
        let services = makeServices(fixture)
        let file = try folder("x").appendingPathComponent("file")
        try Data([1]).write(to: file)
        XCTAssertThrowsError(try services.setOutputFolder(file)) { XCTAssertEqual($0 as? SettingsError, .notWritable) }
        XCTAssertThrowsError(try services.setModelFolder(file)) { XCTAssertEqual($0 as? SettingsError, .notWritable) }
        XCTAssertEqual(services.settings.outputFolder.path, fixture.output.path, "the old value stays")
        XCTAssertEqual(services.store.root.path, fixture.store.root.path)
    }

    func testANewModelsFolderIsUsedByTheNextJob() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture)
        let engine = FakeEngine()
        let services = makeServices(fixture, engine: engine)
        XCTAssertEqual(services.installed.map(\.id), ["flux2-klein-4b-q4"])

        let root = try folder("other-models")
        let other = ModelStore(root: root)
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture, store: other) }
        try services.setModelFolder(root)
        XCTAssertEqual(services.store.root.path, root.path)
        XCTAssertEqual(services.settings.modelFolder.path, root.path)
        XCTAssertEqual(services.installed.map(\.id), JobRunnerTests.variantIDs)

        _ = try await create(services)
        let requests = await engine.requests
        let request = try XCTUnwrap(requests.last)
        XCTAssertEqual(request.modelDirectory.path, root.path)
    }

    func testTheEnvironmentVariableWinsAndLocksTheModelsFolder() throws {
        let fixture = try makeFixture()
        let envRoot = try folder("env-models")
        let services = makeServices(fixture, environment: ["IMAGEN_MODELS_ROOT": envRoot.path])
        XCTAssertEqual(services.store.root.path, envRoot.path)
        XCTAssertTrue(services.modelFolderFromEnvironment)
        XCTAssertThrowsError(try services.setModelFolder(try folder("elsewhere"))) {
            XCTAssertEqual($0 as? SettingsError, .setByEnvironment)
        }
        XCTAssertEqual(services.store.root.path, envRoot.path)
    }

    private func startJob(_ services: AppServices, engine: FakeEngine) async throws {
        services.studio.prompt = "a red square"
        services.studio.generate()
        for _ in 0..<1000 where !(await engine.started) { try await Task.sleep(for: .milliseconds(5)) }
        let started = await engine.started
        XCTAssertTrue(started)
    }

    func testModelsCantChangeWhileAJobRuns() async throws {
        let fixture = try makeFixture()
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture) }
        let engine = FakeEngine(.waitForCancel)
        let services = makeServices(fixture, engine: engine)
        try await startJob(services, engine: engine)

        XCTAssertTrue(services.isBusy)
        XCTAssertThrowsError(try services.setModelFolder(try folder("later"))) {
            XCTAssertEqual($0 as? SettingsError, .jobRunning)
        }
        let bf16 = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-bf16"))
        XCTAssertThrowsError(try services.delete(bf16)) { XCTAssertEqual($0 as? SettingsError, .jobRunning) }
        XCTAssertTrue(fixture.store.isInstalled(bf16, in: fixture.catalog))

        services.studio.cancel()
        try await waitFor({ !services.isBusy }, timeout: .seconds(5))
        try services.delete(bf16)
    }

    /// Cancel returns the studio to idle at once, but the job's task may still be loading or downloading: models stay
    /// locked until it has really stopped.
    func testModelsStayLockedUntilACancelledJobStops() async throws {
        let fixture = try makeFixture()
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture) }
        let gate = Gate()
        let engine = FakeEngine(.holdUntil(gate))
        let services = makeServices(fixture, engine: engine)
        try await startJob(services, engine: engine)

        services.studio.cancel()
        XCTAssertFalse(services.studio.isRunning)
        XCTAssertTrue(services.isBusy, "the cancelled job's task hasn't returned yet")
        let later = try folder("later")
        XCTAssertThrowsError(try services.setModelFolder(later)) { XCTAssertEqual($0 as? SettingsError, .jobRunning) }
        let bf16 = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-bf16"))
        XCTAssertThrowsError(try services.delete(bf16)) { XCTAssertEqual($0 as? SettingsError, .jobRunning) }

        await gate.open()
        try await waitFor({ !services.isBusy }, timeout: .seconds(5))
        try services.delete(bf16)
        try services.setModelFolder(later)
        XCTAssertEqual(services.store.root.path, later.path)
    }

    /// A job cancelled before its task has run a single line still counts as running until that task returns.
    func testACancelRightAfterStartingStillLocksModels() async throws {
        let fixture = try makeFixture()
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture) }
        let services = makeServices(fixture)
        services.studio.prompt = "a red square"
        services.studio.generate()
        services.studio.cancel() // no await in between: the job's task hasn't begun
        XCTAssertFalse(services.studio.isRunning)
        XCTAssertTrue(services.isBusy, "the job's task exists, so models stay locked")
        try await waitFor({ !services.isBusy }, timeout: .seconds(5))
    }

    func testChoosingTheCurrentModelsFolderKeepsTheStore() throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture)
        let services = makeServices(fixture)
        let generation = services.storeGeneration
        try services.setModelFolder(fixture.store.root)
        XCTAssertEqual(services.storeGeneration, generation, "no second downloader on the same folder")
        try services.setModelFolder(try folder("other"))
        XCTAssertEqual(services.storeGeneration, generation + 1)
    }

    func testLaunchNeverChangesTheStoredTier() throws {
        let fixture = try makeFixture()
        for stored in [MemoryTier.small, .large, .xlarge] {
            let services = makeServices(fixture, memory: 36 * gib) { $0.chosenTier = stored }
            XCTAssertEqual(services.settings.chosenTier, stored)
            XCTAssertEqual(services.tier, stored)
        }
    }

    #if DEBUG
    func testTheDebugTierVariableAppliesWithoutBeingSaved() throws {
        let fixture = try makeFixture()
        let services = makeServices(fixture, environment: ["IMAGEN_FORCED_TIER": "large"]) { $0.chosenTier = .small }
        XCTAssertEqual(services.tier, .large)
        XCTAssertEqual(services.settings.chosenTier, .small, "the stored choice is untouched")
        let garbage = makeServices(fixture, environment: ["IMAGEN_FORCED_TIER": "huge"])
        XCTAssertEqual(garbage.tier, .xlarge)
        XCTAssertNil(garbage.settings.chosenTier)
    }
    #endif

    func testDeleteRemovesTheModelAndUpdatesTheList() throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture)
        try install("flux2-klein-4b-q8", in: fixture)
        let services = makeServices(fixture)
        let eightBit = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-q8"))
        try services.delete(eightBit)
        XCTAssertEqual(services.installed.map(\.id), ["flux2-klein-4b-q4"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.store.root.appendingPathComponent("models/flux2-klein-4b-q8").path))
    }

    func testRefreshPicksUpNewDownloads() throws {
        let fixture = try makeFixture()
        let services = makeServices(fixture)
        XCTAssertEqual(services.installed, [])
        try install("flux2-klein-4b-q8", in: fixture)
        services.refreshInstalled()
        XCTAssertEqual(services.installed.map(\.id), ["flux2-klein-4b-q8"])
    }

    func testAppearance() throws {
        let services = makeServices(try makeFixture())
        XCTAssertEqual(services.settings.appearance, .dark)
        services.setAppearance(.light)
        XCTAssertEqual(services.settings.appearance, .light)
    }

    #if DEBUG
    func testTheNoModelsScreenshotGreysEverythingOutWhateverIsInstalled() async throws {
        let fixture = try makeFixture()
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture) }
        let services = makeServices(fixture)
        services.setChosenTier(.medium)
        XCTAssertTrue(services.studio.isAvailable(.generate))

        try await services.stageScreenshot(.noModels(prompt: "a lighthouse at dusk"))

        let eightBit = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-q8"))
        for feature in AppFeature.flux {
            XCTAssertEqual(services.studio.availability[feature], .unavailable(.noModel(recommended: eightBit)))
        }
        XCTAssertEqual(services.studio.prompt, "a lighthouse at dusk")
        XCTAssertFalse(services.studio.canGenerate)
        XCTAssertFalse(services.isBusy)
        XCTAssertEqual(services.installed.count, 3, "Settings still lists the real models")
    }
    #endif

    func testTheStudioStartsWithTheStoredStyleAndSavesNewOnes() throws {
        let fixture = try makeFixture()
        let services = makeServices(fixture) { settings in
            settings.style = .silverAge
        }
        XCTAssertEqual(services.studio.style, .silverAge)
        services.studio.style = .graffiti
        XCTAssertEqual(services.settings.style, .graffiti)
    }
}

extension AppServicesTests {
    /// The app's runner gets the key store, through every rebuild: an Uncensored image comes out stamped.
    func testTheRunnerStampsWithTheServicesKey() async throws {
        let fixture = try uncensoredFixture()
        let services = makeServices(fixture, provenanceKeys: InMemoryProvenanceKeyStore(key: Self.provenanceKey)) {
            $0.adultContent = true
        }
        try services.setOutputFolder(try folder("other-output"))
        services.studio.style = .adultPhoto
        services.studio.prompt = "a woman on a beach"
        services.studio.generate()
        try await waitFor({ !services.studio.isRunning }, timeout: .seconds(10))
        guard case let .done(url) = services.studio.phase else { return XCTFail("\(services.studio.phase)") }
        let stamp = try XCTUnwrap(ImageExporter.metadata(at: url)[ProvenanceStamp.metadataKey])
        XCTAssertTrue(ProvenanceStamp.verify(try ImageLoader.load(url), stamp: stamp, key: Self.provenanceKey))
    }
}
