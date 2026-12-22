import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Click-to-select driven by hand: records each call, answers from a queue (else `fallback`), and can hold clicks
/// (until `release`) or warm-ups (until cancelled).
@MainActor
final class FakeSelect {
    struct Call: Equatable {
        let key: UUID
        let point: CGPoint?
    }

    private(set) var calls: [Call] = []
    var results: [Result<RegionMask?, Error>] = []
    var fallback: RegionMask?
    var holdsClicks = false
    var holdsWarmUps = false
    /// Warm-ups wait for `releaseWarmUps` even when cancelled, like a Core ML compile or encode in progress.
    var warmUpsIgnoreCancel = false
    private var heldWarmUps: [CheckedContinuation<Void, Never>] = []
    private(set) var cancelledWarmUps = 0
    private var held: [CheckedContinuation<Void, Never>] = []

    var clicks: [Call] { calls.filter { $0.point != nil } }
    var warmUps: [Call] { calls.filter { $0.point == nil } }

    nonisolated var select: StudioState.Select {
        { _, key, point in try await self.run(key, point) }
    }

    private func run(_ key: UUID, _ point: CGPoint?) async throws -> RegionMask? {
        calls.append(Call(key: key, point: point))
        guard point != nil else {
            if warmUpsIgnoreCancel { await withCheckedContinuation { heldWarmUps.append($0) } }
            if holdsWarmUps {
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    cancelledWarmUps += 1
                    throw error
                }
            }
            return nil
        }
        if holdsClicks { await withCheckedContinuation { held.append($0) } }
        return try (results.isEmpty ? .success(fallback) : results.removeFirst()).get()
    }

    func release() {
        held.forEach { $0.resume() }
        held = []
    }

    func releaseWarmUps() {
        heldWarmUps.forEach { $0.resume() }
        heldWarmUps = []
    }
}

@MainActor
final class StudioStateSelectTests: XCTestCase {
    var images: ImageFixtures!
    var fake = FakeSelect()
    let stroke = BrushStroke(points: [CGPoint(x: 150, y: 100)], radius: 30, erases: false)
    static let size = CGSize(width: 300, height: 200)

    override func setUpWithError() throws {
        images = try ImageFixtures()
        fake = FakeSelect()
        fake.fallback = try Self.region()
    }

    override func tearDown() {
        images.remove()
    }

    /// A region on the 300 × 200 image: a block of cells, with `scores` (more than one: other outlines that differ).
    static func region(scores: [Float] = [0.9], columns: Range<Int> = 100..<150) throws -> RegionMask {
        let logits = scores.indices.map { index in
            RegionMaskTests.grid { columns.contains($0) && $1 > 10 + index * 20 }
        }
        return try XCTUnwrap(RegionMask(point: CGPoint(x: 150, y: 100), imageSize: size, logits: logits, scores: scores))
    }

    func png(_ name: String = "photo.png") throws -> URL {
        try images.write(images.solid(width: 300, height: 200), as: .png, name: name)
    }

    func openedState(_ job: FakeJob? = nil, tool: MaskTool = .brush,
                     subject: @escaping @Sendable (CGImage) async -> CGPoint = { _ in CGPoint(x: 1, y: 2) })
        async throws -> StudioState {
        let state = StudioState(run: (job ?? FakeJob()).runner, select: fake.select, subjectPoint: subject)
        state.maskTool = tool
        state.open(try png())
        try await waitFor { state.source != nil }
        return state
    }

    func click(_ state: StudioState, _ mode: SelectMode = .replace, at point: CGPoint = CGPoint(x: 150, y: 100))
        async throws {
        state.select(at: point, mode: mode)
        try await waitFor { !state.isSelecting }
    }

    // MARK: - Clicks

    func testAPlainClickReplacesTheMaskAndUndoBringsItBack() async throws {
        let state = try await openedState()
        state.addStroke(stroke)
        try await click(state)
        let region = try Self.region()
        XCTAssertEqual(state.maskLayers, [.region(region, erases: false)])
        XCTAssertEqual(fake.clicks.map(\.point), [CGPoint(x: 150, y: 100)])
        XCTAssertEqual(state.undoMaskTitle, "Undo Selection")
        state.undoMask()
        XCTAssertEqual(state.maskLayers, [.stroke(stroke)])
        XCTAssertEqual(state.selectAnnouncement, StudioState.selectAnnouncement(coverage: region.coverage))
    }

    func testShiftAddsAndOptionTakesAway() async throws {
        let state = try await openedState()
        state.addStroke(stroke)
        try await click(state, .add)
        try await click(state, .subtract)
        let region = try Self.region()
        XCTAssertEqual(state.maskLayers, [.stroke(stroke), .region(region, erases: false), .region(region, erases: true)])
    }

    func testOptionOnAnEmptyMaskSaysSo() async throws {
        let state = try await openedState()
        state.select(at: CGPoint(x: 5, y: 5), mode: .subtract)
        XCTAssertEqual(state.selectMessage, StudioState.selectNothingToSubtract)
        XCTAssertEqual(state.selectMessage, "Nothing to take away yet.")
        XCTAssertFalse(state.isSelecting)
        XCTAssertEqual(fake.calls, [])
        XCTAssertEqual(state.maskLayers, [])
    }

    func testALowScoreRegionIsKeptWithAMessage() async throws {
        fake.fallback = try Self.region(scores: [0.5])
        let state = try await openedState()
        try await click(state)
        XCTAssertEqual(state.maskLayers.count, 1)
        XCTAssertEqual(state.selectMessage,
                       "Not sure about that one. Try Next outline, or Shift-click to add more.")
    }

    func testNothingFoundAddsNoLayer() async throws {
        fake.fallback = nil
        let state = try await openedState()
        state.addStroke(stroke)
        try await click(state)
        XCTAssertEqual(state.maskLayers, [.stroke(stroke)])
        XCTAssertEqual(state.selectMessage, "Nothing found there. Try another spot, or use the brush.")
        XCTAssertEqual(state.undoMaskTitle, "Undo Brush Stroke")
        XCTAssertEqual(state.selectAnnouncement, state.selectMessage)
    }

    func testFailuresSayWhatHappened() async throws {
        let state = try await openedState()
        fake.results = [.failure(JobError.engine("boom")), .failure(JobError.memory(neededBytes: 1, availableBytes: 0))]
        try await click(state)
        XCTAssertEqual(state.selectMessage, "Couldn't select there. Try another spot, or use the brush.")
        try await click(state)
        XCTAssertEqual(state.selectMessage, StudioState.message(for: .memory(neededBytes: 1, availableBytes: 0)))
        XCTAssertEqual(state.maskLayers, [])
        XCTAssertEqual(state.phase, .idle, "never the job's phase")
    }

    func testAMissingModelAsksForAnAvailabilityRefresh() async throws {
        let state = try await openedState()
        var refreshes = 0
        state.onSelectModelMissing = {
            refreshes += 1
            state.setAvailability([.select: .unavailable(.notAvailableYet)])
        }
        fake.results = [.failure(JobError.modelMissing)]
        try await click(state)
        XCTAssertEqual(refreshes, 1)
        XCTAssertNil(state.selectMessage, "the banner explains it")
    }

    /// The refresh still finds the model installed (the engine's view differs): the click says it failed.
    func testAMissingModelThatStillCountsAsInstalledSaysTheClickFailed() async throws {
        let state = try await openedState()
        state.onSelectModelMissing = {}
        fake.results = [.failure(JobError.modelMissing)]
        try await click(state)
        XCTAssertEqual(state.selectMessage, StudioState.selectFailed)
        XCTAssertEqual(state.selectAnnouncement, StudioState.selectFailed)
    }

    func testTheNextClickClearsTheMessage() async throws {
        fake.fallback = nil
        let state = try await openedState()
        try await click(state)
        XCTAssertNotNil(state.selectMessage)
        fake.fallback = try Self.region()
        try await click(state)
        XCTAssertNil(state.selectMessage)
    }

    func testAClickWhileOneDecodesIsIgnoredAndEditWaits() async throws {
        let state = try await openedState()
        state.editPrompt = "a cat"
        XCTAssertTrue(state.canEdit)
        fake.holdsClicks = true
        state.select(at: CGPoint(x: 10, y: 10), mode: .replace)
        try await waitFor { self.fake.clicks.count == 1 }
        XCTAssertTrue(state.isSelecting)
        XCTAssertFalse(state.canEdit)
        XCTAssertFalse(state.canSelect)
        state.select(at: CGPoint(x: 20, y: 20), mode: .add)
        fake.release()
        try await waitFor { !state.isSelecting }
        XCTAssertEqual(fake.clicks.count, 1)
        XCTAssertTrue(state.canEdit)
    }

    func testASlowClickSaysItIsGettingReady() async throws {
        let state = try await openedState()
        fake.holdsClicks = true
        state.select(at: CGPoint(x: 10, y: 10), mode: .replace)
        try await waitFor({ state.selectMessage == "Getting click-to-select ready…" }, timeout: .seconds(2))
        fake.release()
        try await waitFor { !state.isSelecting }
        XCTAssertNil(state.selectMessage)
    }

    func testNoClicksWhenTheyCantApply() async throws {
        let job = FakeJob()
        let state = try await openedState(job)
        XCTAssertTrue(state.canSelect)
        state.editTask = .instruct
        XCTAssertFalse(state.canSelect)
        state.editTask = .remove
        XCTAssertTrue(state.canSelect)
        state.setAvailability([.select: .unavailable(.notAvailableYet)])
        XCTAssertFalse(state.canSelect)
        state.setAvailability([:])
        state.edit() // Remove with no mask: a message, no job
        state.addStroke(stroke)
        state.edit()
        try await waitFor { job.started }
        XCTAssertFalse(state.canSelect, "a job runs")
        state.select(at: .zero, mode: .add)
        XCTAssertEqual(fake.clicks, [])
        state.cancel()
        XCTAssertTrue(StudioState(run: job.runner).canSelect == false, "no select closure: no clicks")
    }

    func testAResultForAnImageNoLongerOpenIsDropped() async throws {
        let state = try await openedState()
        let firstKey = state.imageKey
        fake.holdsClicks = true
        state.select(at: CGPoint(x: 10, y: 10), mode: .replace)
        try await waitFor { self.fake.clicks.count == 1 }
        state.open(try png("other.png"))
        try await waitFor { state.imageKey != firstKey }
        XCTAssertFalse(state.isSelecting)
        fake.release()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(state.maskLayers, [])
        XCTAssertEqual(fake.clicks.first?.key, firstKey)
        XCTAssertNil(state.undoMaskTitle)
    }

    // MARK: - Warm-up

    func testChoosingSelectWarmsUpOnce() async throws {
        let state = try await openedState()
        XCTAssertEqual(fake.warmUps, [])
        state.maskTool = .select
        try await waitFor { self.fake.warmUps.count == 1 }
        state.maskTool = .brush
        state.maskTool = .select
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(fake.warmUps, [FakeSelect.Call(key: state.imageKey, point: nil)], "once per image")
        state.open(try png("next.png"))
        try await waitFor { self.fake.warmUps.count == 2 }
        XCTAssertEqual(fake.warmUps.last?.key, state.imageKey, "opening with Select chosen warms up the new image")
    }

    func testNoWarmUpOutsideReplaceAndRemove() async throws {
        let state = StudioState(run: FakeJob().runner, select: fake.select)
        state.maskTool = .select
        for task in [ImageTask.upscale, .instruct, .extend] {
            state.editTask = task
            state.open(try png("\(task.rawValue).png"))
            try await waitFor { state.sourceName == "\(task.rawValue).png" }
        }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(fake.calls, [])
        state.editTask = .remove
        try await waitFor { self.fake.warmUps.count == 1 }
        XCTAssertEqual(fake.warmUps.first?.key, state.imageKey, "choosing Remove warms up the open image")
    }

    func testNoWarmUpWithoutTheModel() async throws {
        let state = StudioState(run: FakeJob().runner, select: fake.select)
        state.setAvailability([.select: .unavailable(.notAvailableYet)])
        state.open(try png())
        try await waitFor { state.source != nil }
        state.maskTool = .select
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(fake.calls, [])
    }

    func testAJobCancelsAWarmUp() async throws {
        fake.holdsWarmUps = true
        let job = FakeJob()
        let state = try await openedState(job, tool: .select)
        try await waitFor { self.fake.warmUps.count == 1 }
        state.editTask = .remove
        state.addStroke(stroke)
        state.edit()
        try await waitFor { self.fake.cancelledWarmUps == 1 }
        job.fail(CancellationError())
    }

    func testTheMaskToolIsReported() async throws {
        let state = StudioState(run: FakeJob().runner)
        var reported: [MaskTool] = []
        state.onMaskToolChange = { reported.append($0) }
        state.restoreMaskTool(.select)
        XCTAssertEqual(state.maskTool, .select)
        state.maskTool = .brush
        state.maskTool = .brush
        XCTAssertEqual(reported, [.brush], "restoring isn't reported; no change isn't either")
    }
}
