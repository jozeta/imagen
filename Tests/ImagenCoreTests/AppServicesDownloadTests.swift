import Foundation
import XCTest
@testable import ImagenCore

/// Models download only when asked (Settings → Models or the studio's banner); features follow what is installed.
extension AppServicesTests {
    private func serve(_ fixture: Fixture) {
        let contents = fixture.contents
        StubProtocol.reset { request in .body(status: 200, data: contents[request.url!.lastPathComponent] ?? Data()) }
    }

    private func variant(_ id: String, _ fixture: Fixture) throws -> ModelVariant {
        try XCTUnwrap(fixture.catalog.variant(id: id))
    }

    func testFeaturesFollowTheInstalledModelsAndTheTier() throws {
        let fixture = try makeFixture()
        let services = makeServices(fixture, memory: 36 * (1 << 30))
        let eightBit = try variant("flux2-klein-4b-q8", fixture)
        for feature in AppFeature.allCases {
            XCTAssertEqual(services.studio.availability[feature], .unavailable(.noModel(recommended: eightBit)))
        }

        try install("flux2-klein-4b-q4", in: fixture)
        services.refreshInstalled()
        XCTAssertEqual(services.studio.availability[.generate], .available(try variant("flux2-klein-4b-q4", fixture)))

        services.setChosenTier(.small)
        XCTAssertEqual(services.studio.availability[.instruct], .available(try variant("flux2-klein-4b-q4", fixture)))
        try services.delete(try variant("flux2-klein-4b-q4", fixture))
        XCTAssertEqual(services.studio.availability[.replace],
                       .unavailable(.noModel(recommended: try variant("flux2-klein-4b-q4", fixture))))
    }

    func testADownloadInstallsTheModelAndTurnsItsFeaturesOn() async throws {
        let fixture = try makeFixture()
        serve(fixture)
        let services = makeServices(fixture, memory: 36 * (1 << 30))
        let eightBit = try variant("flux2-klein-4b-q8", fixture)
        XCTAssertFalse(services.studio.isAvailable(.generate))

        try services.download(eightBit)
        XCTAssertNotNil(services.downloads[eightBit.id])
        XCTAssertTrue(services.isBusy, "a download locks the models folder and removals")

        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertEqual(services.installed.map(\.id), [eightBit.id])
        XCTAssertEqual(services.studio.availability[.generate], .available(eightBit))
        XCTAssertTrue(services.downloadFailures.isEmpty)
        XCTAssertEqual(StubProtocol.requests.count, 1)
        XCTAssertEqual(services.modelRows.first { $0.id == eightBit.id }?.action,
                       .remove(freedBytes: Int64(fixture.contents["weights-1.bin"]!.count)))
    }

    func testACancelledDownloadLeavesNoMessageAndNoModel() async throws {
        let fixture = try makeFixture()
        StubProtocol.reset { _ in .stall(status: 200, data: Data()) }
        let services = makeServices(fixture)
        let bf16 = try variant("flux2-klein-4b-bf16", fixture)

        try services.download(bf16)
        for _ in 0..<500 where StubProtocol.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(services.modelRows.first { $0.id == bf16.id }?.action, .downloading(0))
        services.cancelDownload(bf16)

        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertTrue(services.downloadFailures.isEmpty)
        XCTAssertEqual(services.installed, [])
        XCTAssertFalse(services.isBusy)
    }

    func testAFailedDownloadSaysWhy() async throws {
        let fixture = try makeFixture()
        StubProtocol.reset { _ in .body(status: 503, data: Data()) }
        let services = makeServices(fixture)
        let bf16 = try variant("flux2-klein-4b-bf16", fixture)

        try services.download(bf16)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))

        XCTAssertEqual(services.downloadFailure(for: bf16),
                       "The download didn't finish. Check your connection and try again.")
        XCTAssertFalse(services.studio.isAvailable(.generate))
    }

    func testRemovalsAndTheModelsFolderWaitForADownload() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture)
        StubProtocol.reset { _ in .stall(status: 200, data: Data()) }
        let services = makeServices(fixture)
        let bf16 = try variant("flux2-klein-4b-bf16", fixture)
        try services.download(bf16)

        XCTAssertThrowsError(try services.delete(try variant("flux2-klein-4b-q4", fixture))) {
            XCTAssertEqual($0 as? SettingsError, .downloading)
        }
        XCTAssertThrowsError(try services.setModelFolder(try folder("later"))) {
            XCTAssertEqual($0 as? SettingsError, .downloading)
        }
        services.cancelDownload(bf16)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        try services.delete(try variant("flux2-klein-4b-q4", fixture))
    }

    func testNoDownloadWhileAJobRuns() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture)
        StubProtocol.reset { _ in .body(status: 500, data: Data()) }
        let engine = FakeEngine(.waitForCancel)
        let services = makeServices(fixture, engine: engine)
        services.studio.prompt = "a red square"
        services.studio.generate()
        for _ in 0..<1000 where !(await engine.started) { try await Task.sleep(for: .milliseconds(5)) }

        XCTAssertThrowsError(try services.download(try variant("flux2-klein-4b-bf16", fixture))) {
            XCTAssertEqual($0 as? SettingsError, .jobRunning)
        }
        XCTAssertEqual(StubProtocol.requests.count, 0)
        services.studio.cancel()
        try await waitFor({ !services.isBusy }, timeout: .seconds(5))
    }

    func testAModelThatNeedsAnAccountIsNotDownloaded() async throws {
        let fixture = try makeFixture()
        StubProtocol.reset { _ in .body(status: 500, data: Data()) }
        let services = makeServices(fixture)
        await services.account.refresh()
        var gated = try variant("flux2-klein-4b-bf16", fixture)
        gated.needsAccount = true
        XCTAssertThrowsError(try services.download(gated)) { XCTAssertEqual($0 as? SettingsError, .needsAccount) }
        XCTAssertTrue(services.downloads.isEmpty)
    }

    /// A failure stays with its model: another model's download starting doesn't clear it.
    func testAFailureSurvivesAnotherModelsDownload() async throws {
        let fixture = try makeFixture()
        StubProtocol.reset { _ in .body(status: 503, data: Data()) }
        let services = makeServices(fixture)
        let bf16 = try variant("flux2-klein-4b-bf16", fixture)
        let fourBit = try variant("flux2-klein-4b-q4", fixture)
        try services.download(bf16)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertNotNil(services.downloadFailure(for: bf16))

        StubProtocol.reset { _ in .stall(status: 200, data: Data()) }
        try services.download(fourBit)
        XCTAssertNotNil(services.downloadFailure(for: bf16), "B starting keeps A's failure")
        XCTAssertNil(services.downloadFailure(for: fourBit))
        services.cancelDownload(fourBit)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))

        StubProtocol.reset { _ in .stall(status: 200, data: Data()) }
        try services.download(bf16)
        XCTAssertNil(services.downloadFailure(for: bf16), "retrying a model clears its own failure")
        services.cancelDownload(bf16)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
    }
}
