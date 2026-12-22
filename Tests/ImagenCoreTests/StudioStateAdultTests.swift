import CoreGraphics
import Foundation
import XCTest
import os
@testable import ImagenCore

/// Settings → Adult content in the studio: Adult styles show only while it is on, make images from text only, and a
/// stored or reused Adult style with it off falls back to the default style.
@MainActor
final class StudioStateAdultTests: XCTestCase {
    private let output = URL(fileURLWithPath: "/tmp/imagen-tests/2026-12-22 16.40.00.png")
    private var images: ImageFixtures!

    override func setUpWithError() throws {
        images = try ImageFixtures()
    }

    override func tearDown() {
        images.remove()
    }

    private func adultState(_ fake: FakeJob? = nil, improve: StudioState.Improve? = nil) -> StudioState {
        let state = StudioState(run: (fake ?? FakeJob()).runner, improve: improve)
        state.setAdultContent(true)
        state.style = .adultPhoto
        return state
    }

    private func adultItem() -> HistoryItem {
        HistoryItem(file: output, date: Date(), task: .create, style: .adultPainting, prompt: "a woman on a beach",
                    variantID: "", seed: 0, width: 1024, height: 1024)
    }

    func testTurningOffFallsBackToTheDefaultStyle() {
        let state = adultState()
        var saved: [Style] = []
        state.onChoiceChange = { saved.append($0) }
        state.setAdultContent(false)
        XCTAssertFalse(state.adultContent)
        XCTAssertEqual(state.style, .defaultStyle)
        XCTAssertEqual(saved, [.defaultStyle], "the fallback is saved")
    }

    func testAStoredAdultStyleWhileOffIsTheDefault() {
        let state = StudioState(run: FakeJob().runner)
        state.restoreStyle(.adultIllustration)
        XCTAssertEqual(state.style, .defaultStyle)
        state.setAdultContent(true)
        state.restoreStyle(.adultIllustration)
        XCTAssertEqual(state.style, .adultIllustration)
    }

    func testReferencesAreNotSentWithAnAdultStyle() async throws {
        let fake = FakeJob()
        let state = adultState(fake)
        state.references = [StudioState.ReferenceImage(image: images.solid(width: 64, height: 64), name: "face.png")]
        XCTAssertFalse(state.canAddReferences)
        XCTAssertEqual(state.adultBlockReason, "Uncensored styles make images from text only.")
        state.prompt = "a woman on a beach"
        state.generate()
        try await waitFor { fake.started }
        XCTAssertEqual(fake.requests.last?.references.count, 0)
        XCTAssertEqual(state.references.count, 1, "kept, greyed, for another style")
        fake.succeed(output)
        try await waitFor { !state.isRunning }
    }

    func testAnAdultStyleUsesTheAdultFeature() {
        let state = adultState()
        XCTAssertEqual(state.currentFeature, .adult)
        state.setAvailability([.generate: .available(RoutingImageEngineTests.variant("f", engine: .flux2)),
                               .adult: .unavailable(.noModel(recommended: RoutingImageEngineTests.variant("z", engine: .zImage)))])
        state.prompt = "a woman on a beach"
        XCTAssertFalse(state.canGenerate, "Generate follows Z-Image, not FLUX")
        state.style = .standard
        XCTAssertTrue(state.canGenerate)
        XCTAssertNil(state.adultBlockReason)
    }

    /// Turning Adult content off stops an Adult Improve and puts the user's text back.
    func testTurningOffStopsARunningAdultImprove() async throws {
        let state = adultState(improve: { _, _, _, onText in
            _ = onText("Uncensored rewrite")
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return "Uncensored rewrite, finished"
        })
        state.prompt = "a woman on a beach"
        state.improve()
        XCTAssertTrue(state.isImproving)
        state.setAdultContent(false)
        XCTAssertFalse(state.isImproving)
        XCTAssertEqual(state.prompt, "a woman on a beach")
        XCTAssertNil(state.improvement)
    }

    /// Improve works with an Adult style, and sends no reference images (Adult styles make images from text only).
    func testImproveWorksWithAnAdultStyleWithoutReferences() async throws {
        let sent = OSAllocatedUnfairLock<Int?>(initialState: nil)
        let state = adultState(improve: { prompt, _, images, _ in sent.withLock { $0 = images.count }; return prompt })
        state.references = [StudioState.ReferenceImage(image: images.solid(width: 64, height: 64), name: "a.png")]
        state.prompt = "a woman on a beach"
        XCTAssertTrue(state.canImprove)
        state.improve()
        for _ in 0..<200 where sent.withLock({ $0 }) == nil { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(sent.withLock { $0 }, 0)
    }

    func testEditIsBlockedWithAnAdultStyle() async throws {
        let state = adultState()
        state.open(try images.write(images.solid(width: 300, height: 200), as: .png, name: "photo.png"))
        try await waitFor { state.source != nil }
        state.editTask = .instruct
        state.editPrompt = "make it night"
        XCTAssertFalse(state.canEdit)
        state.style = .standard
        XCTAssertTrue(state.canEdit)
    }

    /// Extend, Remove and Upscale take their look from the photo and show no style menu: an Adult style left chosen
    /// doesn't block them, and the job gets the default style.
    func testEditsWithoutAStyleIgnoreAnAdultStyle() async throws {
        let fake = FakeJob()
        let state = adultState(fake)
        state.open(try images.write(images.solid(width: 300, height: 200), as: .png, name: "photo.png"))
        try await waitFor { state.source != nil }
        state.editTask = .extend
        XCTAssertTrue(state.canEdit)
        state.edit()
        try await waitFor { fake.started }
        XCTAssertEqual(fake.requests.last?.style, .defaultStyle)
        XCTAssertEqual(state.style, .adultPhoto, "the chosen style stays for Generate Image")
        fake.succeed(output)
        try await waitFor { !state.isRunning }
    }

    /// Turning Adult content off stops a running Adult image; another job runs on.
    func testTurningOffStopsARunningAdultJob() async throws {
        let fake = FakeJob()
        let state = adultState(fake)
        state.prompt = "a woman on a beach"
        state.generate()
        try await waitFor { fake.started }
        state.setAdultContent(false)
        XCTAssertFalse(state.isRunning)

        state.setAdultContent(true)
        state.style = .standard
        state.generate()
        try await waitFor { fake.count == 2 && fake.started }
        state.setAdultContent(false)
        XCTAssertTrue(state.isRunning, "a FLUX job is left alone")
        fake.succeed(output)
        try await waitFor { !state.isRunning }
    }

    func testUseAgainOfAnAdultItemWhenOffUsesTheDefaultStyleAndSaysSo() {
        let state = StudioState(run: FakeJob().runner)
        state.useAgain(adultItem())
        XCTAssertEqual(state.style, .defaultStyle)
        XCTAssertEqual(state.prompt, "a woman on a beach")
        XCTAssertEqual(state.referenceMessage, StudioState.adultStylesOffNote)
        XCTAssertEqual(StudioState.adultStylesOffNote, "Uncensored styles are off in Settings.")
    }

    func testUseAgainOfAnAdultItemWhenOnKeepsItsStyle() {
        let state = StudioState(run: FakeJob().runner)
        state.setAdultContent(true)
        state.useAgain(adultItem())
        XCTAssertEqual(state.style, .adultPainting)
        XCTAssertNil(state.referenceMessage)
    }

    /// The feature is named like the switch, so the greyed-out sentences read right.
    func testTheAdultBannerReads() {
        XCTAssertEqual(StudioState.unavailableMessage(.adult, reason: .noModel(recommended:
            RoutingImageEngineTests.variant("Z-Image Turbo", engine: .zImage)), downloadBytes: 20_500_000_000),
                       "Uncensored content needs an image model. Download Z-Image Turbo, 20.5 GB, recommended for this Mac, "
                           + "to turn it on.")
    }

    func testEditToolbarStylesLeaveOutAdult() {
        XCTAssertFalse(StyleGroup.editGroups.contains(.adult))
        XCTAssertEqual(StyleGroup.editGroups, StyleGroup.menuGroups(adultContent: false))
    }
}
