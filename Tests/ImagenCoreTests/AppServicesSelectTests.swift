import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Click-to-select in the app's services: its availability, and clicks through the current runner.
extension AppServicesTests {
    func testTheStudioKnowsWhetherClickToSelectIsAvailable() throws {
        let services = makeServices(try makeFixture())
        XCTAssertEqual(services.studio.availability[.select], .unavailable(.notAvailableYet),
                       "the fixture catalog has no segmenter")
    }

    /// The studio's clicks go through the current runner, and every rebuilt runner keeps the one segmenter (its loaded
    /// model and kept encoding survive a settings change).
    func testEveryRunnerClicksWithTheSameSegmenter() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture)
        let segmenter = FakeSegmentEngine()
        let services = makeServices(fixture, segmenter: segmenter)
        let select = try XCTUnwrap(services.studio.selectRun)
        let image = JobRunnerTests.solid(64, 64, red: 1, green: 0, blue: 0)
        let key = UUID()
        // Each call is counted from the studio's start (`onJobStart`) to its return.
        func counted(_ point: CGPoint?) async throws {
            services.studio.onJobStart?()
            _ = try await select(image, key, point)
        }

        try await counted(CGPoint(x: 3, y: 4))
        try services.setOutputFolder(try folder("Elsewhere"))
        services.setChosenTier(.small)
        try await counted(nil)
        try await counted(CGPoint(x: 5, y: 6))
        XCTAssertFalse(services.isBusy)

        let requests = await segmenter.requests
        let prepared = await segmenter.prepared
        XCTAssertEqual(requests.map(\.point), [CGPoint(x: 3, y: 4), CGPoint(x: 5, y: 6)])
        XCTAssertEqual(prepared.map(\.key), [key], "a nil point is a warm-up")
        XCTAssertEqual(requests.map(\.image.variant.id), ["sam2-1-tiny", "sam2-1-tiny"])
    }

    func testTheMaskToolIsSavedAndRestored() throws {
        let services = makeServices(try makeFixture()) { $0.maskTool = .select }
        XCTAssertEqual(services.studio.maskTool, .select)
        services.studio.maskTool = .brush
        XCTAssertEqual(services.settings.maskTool, .brush)
    }

    /// A click or a warm-up reads SAM's files from the models folder, so removing SAM or moving the folder waits for it
    /// like a job.
    func testRemovingSAMOrMovingModelsWaitsForAClick() async throws {
        try await assertModelsWait { studio in studio.select(at: CGPoint(x: 10, y: 10), mode: .replace) }
    }

    func testRemovingSAMOrMovingModelsWaitsForAWarmUp() async throws {
        try await assertModelsWait { studio in studio.maskTool = .select }
    }

    private func assertModelsWait(_ start: (StudioState) -> Void) async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture)
        let gate = Gate()
        let segmenter = FakeSegmentEngine(result: try JobRunnerSelectTests.region(), gate: gate)
        let services = makeServices(fixture, segmenter: segmenter)
        let images = try ImageFixtures()
        defer { images.remove() }
        services.studio.open(try images.write(images.solid(width: 300, height: 200), as: .png, name: "photo.png"))
        try await waitFor { services.studio.source != nil }
        XCTAssertTrue(services.studio.isAvailable(.select))
        XCTAssertFalse(services.isBusy)

        start(services.studio)
        XCTAssertTrue(services.isBusy, "counted from the start")
        let sam = try XCTUnwrap(fixture.catalog.variant(id: Self.fixtureSAMID))
        XCTAssertThrowsError(try services.delete(sam)) { XCTAssertEqual($0 as? SettingsError, .jobRunning) }
        let later = try folder("later")
        XCTAssertThrowsError(try services.setModelFolder(later)) { XCTAssertEqual($0 as? SettingsError, .jobRunning) }

        await gate.open()
        try await waitFor({ !services.isBusy }, timeout: .seconds(5))
        try services.delete(sam)
        try services.setModelFolder(later)
    }

    /// A download pressed while a click or warm-up still runs is refused with a short wait, not the job's message.
    func testADownloadDuringAWarmUpSaysToTryAgainInAMoment() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture)
        let gate = Gate()
        let services = makeServices(fixture, segmenter: FakeSegmentEngine(gate: gate))
        let images = try ImageFixtures()
        defer { images.remove() }
        services.studio.open(try images.write(images.solid(width: 300, height: 200), as: .png, name: "photo.png"))
        try await waitFor { services.studio.source != nil }
        services.studio.maskTool = .select
        let flux = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-q4"))
        XCTAssertThrowsError(try services.download(flux)) { XCTAssertEqual($0 as? SettingsError, .busyBriefly) }
        XCTAssertEqual(StudioState.message(for: SettingsError.busyBriefly), "Try again in a moment.")
        await gate.open()
        try await waitFor({ !services.isBusy }, timeout: .seconds(5))
    }

    /// Upscale with the Select tool remembered: opening an image warms nothing up, so a download isn't held up.
    func testOpeningOnUpscaleWithSelectChosenBlocksNoDownload() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture)
        let gate = Gate()
        let segmenter = FakeSegmentEngine(gate: gate)
        let services = makeServices(fixture, segmenter: segmenter) { $0.maskTool = .select }
        let images = try ImageFixtures()
        defer { images.remove() }
        services.studio.editTask = .upscale
        services.studio.open(try images.write(images.solid(width: 300, height: 200), as: .png, name: "photo.png"))
        try await waitFor { services.studio.source != nil }
        XCTAssertFalse(services.isBusy)
        let flux = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-q4"))
        XCTAssertNoThrow(try services.download(flux))
        services.cancelDownload(flux)
        let calls = await segmenter.calls
        XCTAssertEqual(calls, 0)
        await gate.open()
    }

    /// The engine says SAM is missing but its files still check out: the click reports a failure instead of nothing.
    func testAMissingModelThatStillChecksOutSaysTheClickFailed() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture)
        let services = makeServices(fixture, segmenter: FakeSegmentEngine(failure: FakeEngineError.modelFilesMissing))
        let images = try ImageFixtures()
        defer { images.remove() }
        services.studio.open(try images.write(images.solid(width: 300, height: 200), as: .png, name: "photo.png"))
        try await waitFor { services.studio.source != nil }
        services.studio.select(at: CGPoint(x: 10, y: 10), mode: .replace)
        try await waitFor { !services.studio.isSelecting }
        XCTAssertTrue(services.studio.isAvailable(.select))
        XCTAssertEqual(services.studio.selectMessage, StudioState.selectFailed)
    }
}
