import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Click-to-select never runs beside FLUX: a click blocks Generate and ✨ Improve, Improve cancels a warm-up, and a
/// cancelled warm-up that ends late leaves a newer one alone.
@MainActor
final class StudioStateSelectOverlapTests: XCTestCase {
    private var images: ImageFixtures!
    private var fake = FakeSelect()
    private let improver = FakeImprove()

    override func setUpWithError() throws {
        images = try ImageFixtures()
        fake = FakeSelect()
        fake.fallback = try StudioStateSelectTests.region()
    }

    override func tearDown() {
        images.remove()
    }

    private func openedState(tool: MaskTool) async throws -> StudioState {
        let state = StudioState(run: FakeJob().runner, improve: improver.improve, select: fake.select,
                                subjectPoint: { _ in CGPoint(x: 1, y: 2) })
        state.maskTool = tool
        state.open(try images.write(images.solid(width: 300, height: 200), as: .png, name: "photo.png"))
        try await waitFor { state.source != nil }
        return state
    }

    func testAClickInFlightBlocksGenerateAndImprove() async throws {
        fake.holdsClicks = true
        let state = try await openedState(tool: .select)
        try await waitFor { !state.isPreparingSelection }
        state.select(at: CGPoint(x: 150, y: 100), mode: .replace)
        try await waitFor { self.fake.clicks.count == 1 }
        state.mode = .create
        state.prompt = "a lighthouse"
        XCTAssertTrue(state.isSelecting)
        XCTAssertFalse(state.canGenerate)
        XCTAssertFalse(state.canImprove)

        fake.release()
        try await waitFor { !state.isSelecting }
        XCTAssertTrue(state.canGenerate)
        XCTAssertTrue(state.canImprove)
    }

    func testStartingImproveCancelsAWarmUp() async throws {
        fake.holdsWarmUps = true
        let state = try await openedState(tool: .select)
        try await waitFor { self.fake.warmUps.count == 1 }
        XCTAssertTrue(state.isPreparingSelection)
        state.mode = .create
        state.prompt = "a lighthouse"

        state.improve()

        XCTAssertTrue(state.isImproving)
        XCTAssertFalse(state.isPreparingSelection)
        try await waitFor { self.fake.cancelledWarmUps == 1 }
    }

    func testALateCancelledWarmUpLeavesTheNewerOneAlone() async throws {
        fake.holdsWarmUps = true
        let state = try await openedState(tool: .select)
        try await waitFor { self.fake.warmUps.count == 1 }
        state.cancelWarmUp()
        state.warmUpSelection()
        XCTAssertEqual(fake.warmUps.count, 1, "B's call hasn't reached the engine yet")
        try await waitFor { self.fake.cancelledWarmUps == 1 && self.fake.warmUps.count == 2 }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(state.isPreparingSelection, "A ending doesn't end B")

        state.cancelWarmUp()
        try await waitFor { self.fake.cancelledWarmUps == 2 }
        XCTAssertFalse(state.isPreparingSelection)
    }

    // MARK: - A cancelled warm-up still running

    func testImproveWaitsForACancelledWarmUpToReturn() async throws {
        fake.warmUpsIgnoreCancel = true
        let state = try await openedState(tool: .select)
        try await waitFor { self.fake.warmUps.count == 1 }
        state.mode = .create
        state.prompt = "a lighthouse"

        state.improve()
        XCTAssertTrue(state.isImproving)
        try await settle()
        XCTAssertTrue(improver.calls.isEmpty, "SAM is still allocating")

        fake.releaseWarmUps()
        try await waitFor { self.improver.calls.count == 1 }
    }

    func testAReplaceJobWaitsForACancelledWarmUpToReturn() async throws {
        fake.warmUpsIgnoreCancel = true
        let job = FakeJob()
        let state = StudioState(run: job.runner, select: fake.select, subjectPoint: { _ in CGPoint(x: 1, y: 2) })
        state.maskTool = .select
        state.open(try images.write(images.solid(width: 300, height: 200), as: .png, name: "photo.png"))
        try await waitFor { self.fake.warmUps.count == 1 }
        state.addStroke(BrushStroke(points: [CGPoint(x: 150, y: 100)], radius: 30, erases: false))
        state.editPrompt = "a boat"

        state.edit()
        XCTAssertTrue(state.isRunning)
        try await settle()
        XCTAssertEqual(job.count, 0, "SAM is still allocating")

        fake.releaseWarmUps()
        try await waitFor { job.count == 1 }
    }

    /// Lets every ready task run (a wrong start would have reached the fake by then).
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(50))
    }
}
