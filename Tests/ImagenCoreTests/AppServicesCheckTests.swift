import Foundation
import XCTest
@testable import ImagenCore

/// A models folder whose files have no verified stamp (chosen in Settings, or from an earlier version) is checked
/// before its models count.
extension AppServicesTests {
    func testAnAdoptedModelsFolderIsCheckedBeforeItsModelsCount() async throws {
        let fixture = try makeFixture()
        let services = makeServices(fixture)
        let root = try folder("adopted-models")
        let other = ModelStore(root: root)
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture, store: other, unchecked: true) }

        try services.setModelFolder(root)

        XCTAssertEqual(services.installed, [], "not counted before the check")
        XCTAssertTrue(services.isBusy, "the folder can't change again while it is checked")
        try await waitFor({ !services.studio.isRunning }, timeout: .seconds(10))
        XCTAssertEqual(services.studio.phase, .idle)
        XCTAssertEqual(services.installed.map(\.id), JobRunnerTests.variantIDs)
        XCTAssertFalse(services.isBusy)
    }

    func testLaunchChecksModelsFromAnEarlierVersion() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture, unchecked: true)
        let services = makeServices(fixture)
        guard case .checking = services.studio.phase else { return XCTFail("got \(services.studio.phase)") }
        try await waitFor({ !services.studio.isRunning }, timeout: .seconds(10))
        XCTAssertEqual(services.installed.map(\.id), ["flux2-klein-4b-q4"])
    }

    func testLaunchWithCheckedModelsStartsNoCheck() throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture)
        let services = makeServices(fixture)
        XCTAssertEqual(services.studio.phase, .idle)
        XCTAssertFalse(services.studio.isRunning)
    }

    /// A cancelled check leaves its models off, and the studio's banner offers to check them instead of a download.
    func testACancelledCheckLeavesTheModelOffUntilCheckModels() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture, unchecked: true)
        let services = makeServices(fixture, memory: 36 * (1 << 30))
        let eightBit = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-q8"))
        services.studio.cancel()
        try await waitFor({ !services.isJobRunning }, timeout: .seconds(5))

        XCTAssertEqual(services.installed, [])
        XCTAssertEqual(services.studio.availability[.generate], .unavailable(.noModel(recommended: eightBit)))
        XCTAssertTrue(services.needsCheck(eightBit))
        XCTAssertFalse(services.needsCheck(try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-bf16"))),
                       "a model that isn't there needs a download, not a check")

        services.checkModels()
        XCTAssertTrue(services.studio.isRunning)
        try await waitFor({ !services.isJobRunning }, timeout: .seconds(10))
        XCTAssertEqual(services.installed.map(\.id), [eightBit.id])
        XCTAssertFalse(services.needsCheck(eightBit))
        XCTAssertTrue(services.studio.isAvailable(.generate))
    }

    /// Another model's files are unchecked (not the recommended one): the banner still offers Check models, which may
    /// turn the feature on without a download.
    func testTheBannerOffersACheckForAnyUncheckedModel() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture, unchecked: true)
        let services = makeServices(fixture, memory: 36 * (1 << 30))
        let eightBit = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-q8"))
        services.studio.cancel()
        try await waitFor({ !services.isJobRunning }, timeout: .seconds(5))
        XCTAssertFalse(services.needsCheck(eightBit), "the recommended model isn't on this Mac")
        XCTAssertTrue(services.hasUncheckedModels)

        let banner = services.banner(for: .generate, reason: .noModel(recommended: eightBit))

        XCTAssertEqual(banner.action, .checkModels)
        XCTAssertEqual(banner.message, "Model files on this Mac haven't been checked yet. Check them first: Generate Image "
                           + "may turn on without a download.")

        services.checkModels()
        try await waitFor({ !services.isJobRunning }, timeout: .seconds(10))
        XCTAssertFalse(services.hasUncheckedModels)
    }

    func testTheBannerOffersADownloadWhenEverythingIsChecked() throws {
        let fixture = try makeFixture()
        let services = makeServices(fixture, memory: 36 * (1 << 30))
        let eightBit = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-q8"))

        XCTAssertEqual(services.banner(for: .generate, reason: .noModel(recommended: eightBit)).action,
                       .download(eightBit))
        XCTAssertEqual(services.banner(for: .generate, reason: .unsupportedMac).action, .none)
    }

    func testExtendsBannerOffersTheDownloadLikeOtherEdits() throws {
        let fixture = try makeFixture()
        let services = makeServices(fixture, memory: 36 * (1 << 30))
        let eightBit = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-q8"))
        let banner = services.banner(for: .extend, reason: .noModel(recommended: eightBit))
        XCTAssertEqual(banner.action, .download(eightBit))
        XCTAssertTrue(banner.message.hasPrefix("Extend needs an image model. Download "), banner.message)
    }

    func testTheStudioWorksOutExtendLayoutsAtTheTiersEditSize() throws {
        let fixture = try makeFixture()
        XCTAssertEqual(makeServices(fixture, memory: 36 * (1 << 30)).studio.extendSide, 1024)
        XCTAssertEqual(makeServices(fixture, memory: 64 * (1 << 30)).studio.extendSide, 1536)
        let services = makeServices(fixture, memory: 64 * (1 << 30))
        services.setChosenTier(.small)
        XCTAssertEqual(services.studio.extendSide, 768)
    }

    /// With a tier chosen in Settings, the banner's model is the one recommended for that tier, as in Settings → Models.
    func testTheBannerNamesTheChosenTier() throws {
        let fixture = try makeFixture()
        let services = makeServices(fixture, memory: 36 * (1 << 30))
        let eightBit = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-q8"))
        XCTAssertTrue(services.banner(for: .generate, reason: .noModel(recommended: eightBit)).message
            .contains("recommended for this Mac"))

        services.setChosenTier(.small)

        let message = services.banner(for: .generate, reason: .noModel(recommended: eightBit)).message
        XCTAssertTrue(message.contains("recommended for the chosen tier"), message)
    }

    /// A check can't start while a model downloads (the downloader writes into the folder being hashed).
    func testCheckModelsWaitsForDownloads() async throws {
        let fixture = try makeFixture()
        StubProtocol.reset { _ in .stall(status: 200, data: Data()) }
        let services = makeServices(fixture)
        try install("flux2-klein-4b-q4", in: fixture, unchecked: true)
        let bf16 = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-bf16"))
        try services.download(bf16)

        services.checkModels()

        XCTAssertFalse(services.studio.isRunning, "no check while a download runs")
        services.cancelDownload(bf16)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        services.checkModels()
        XCTAssertTrue(services.studio.isRunning)
        try await waitFor({ !services.isJobRunning }, timeout: .seconds(10))
    }

    /// ✨ Improve runs through the current runner and counts as a job, so models can't change under it.
    func testImproveRunsThroughTheRunnerAndCountsAsAJob() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(improved: "A black dog in a sunlit park, golden light.")
        let services = makeServices(fixture, engine: engine)
        XCTAssertTrue(services.studio.isAvailable(.improve))
        services.studio.prompt = "a black dog"

        services.studio.improve()

        XCTAssertTrue(services.isJobRunning)
        XCTAssertThrowsError(try services.delete(try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-bf16"))))
        try await waitFor({ !services.isJobRunning }, timeout: .seconds(5))
        XCTAssertEqual(services.studio.prompt, "A black dog in a sunlit park, golden light.")
        let asked = await engine.improveRequests.map(\.prompt)
        XCTAssertEqual(asked, ["a black dog"])
    }
}
