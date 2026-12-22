import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Next outline, the mask's undo stack, the keyboard crosshair, Select subject, the banner and the copy.
extension StudioStateSelectTests {
    // MARK: - Next outline

    func testNextOutlineCyclesTheLastRegionAndIsUndoable() async throws {
        fake.fallback = try Self.region(scores: [0.9, 0.8])
        let state = try await openedState()
        XCTAssertFalse(state.canNextOutline)
        try await click(state)
        XCTAssertTrue(state.canNextOutline)
        let first = try Self.region(scores: [0.9, 0.8])
        state.nextOutline()
        XCTAssertEqual(state.maskLayers, [.region(first.nextOutline(), erases: false)])
        XCTAssertEqual(state.undoMaskTitle, "Undo Selection")
        state.nextOutline()
        XCTAssertEqual(state.maskLayers, [.region(first, erases: false)], "cycles back")
        state.undoMask()
        XCTAssertEqual(state.maskLayers, [.region(first.nextOutline(), erases: false)])
        state.addStroke(stroke)
        XCTAssertFalse(state.canNextOutline, "the last change is a stroke")
    }

    func testNextOutlineNeedsOtherOutlines() async throws {
        let state = try await openedState()
        try await click(state)
        XCTAssertFalse(state.canNextOutline)
        state.nextOutline()
        XCTAssertEqual(state.undoMaskTitle, "Undo Selection")
        XCTAssertEqual(state.maskLayers.count, 1)
    }

    // MARK: - Undo

    func testUndoTitlesAndOrder() async throws {
        let state = try await openedState()
        XCTAssertNil(state.undoMaskTitle)
        XCTAssertFalse(state.canUndoMask)
        state.addStroke(stroke)
        XCTAssertEqual(state.undoMaskTitle, "Undo Brush Stroke")
        try await click(state, .add)
        XCTAssertEqual(state.undoMaskTitle, "Undo Selection")
        state.clearMask()
        XCTAssertEqual(state.undoMaskTitle, "Undo Clear")
        XCTAssertEqual(state.maskLayers, [])
        state.undoMask()
        XCTAssertEqual(state.maskLayers.count, 2)
        state.undoMask()
        XCTAssertEqual(state.maskLayers, [.stroke(stroke)])
        state.undoMask()
        XCTAssertEqual(state.maskLayers, [])
        XCTAssertFalse(state.canUndoMask)
        state.undoMask()
        XCTAssertEqual(state.maskLayers, [])
    }

    func testClearingNothingIsNotAChange() async throws {
        let state = try await openedState()
        state.clearMask()
        XCTAssertNil(state.undoMaskTitle)
    }

    func testTheUndoStackKeeps100Changes() async throws {
        let state = try await openedState()
        for _ in 0..<130 { state.addStroke(stroke) }
        for _ in 0..<StudioState.maskUndoLimit { state.undoMask() }
        XCTAssertEqual(state.maskLayers.count, 30, "the oldest 30 changes can't be undone")
        XCTAssertFalse(state.canUndoMask)
    }

    func testOpeningEmptiesTheUndoStack() async throws {
        let state = try await openedState()
        state.addStroke(stroke)
        let key = state.imageKey
        state.open(try png("next.png"))
        try await waitFor { state.imageKey != key }
        XCTAssertFalse(state.canUndoMask)
        XCTAssertEqual(state.maskLayers, [])
    }

    // MARK: - Keyboard crosshair

    func testTheCrosshairStartsAtTheCentreAndMoves() async throws {
        let state = try await openedState()
        XCTAssertNil(state.crosshair)
        state.moveCrosshair(across: 1, down: 0, large: false)
        XCTAssertEqual(state.crosshair, CGPoint(x: 150, y: 100), "the first press shows it at the centre")
        state.moveCrosshair(across: 1, down: 0, large: false)
        XCTAssertEqual(state.crosshair, CGPoint(x: 156, y: 100), "2 % of 300")
        state.moveCrosshair(across: 0, down: -1, large: true)
        XCTAssertEqual(state.crosshair, CGPoint(x: 156, y: 80), "10 % of 200")
        for _ in 0..<20 { state.moveCrosshair(across: -1, down: 1, large: true) }
        XCTAssertEqual(state.crosshair, CGPoint(x: 0, y: 199), "held on the image")
        state.selectAtCrosshair(mode: .add)
        try await waitFor { !state.isSelecting }
        XCTAssertEqual(fake.clicks.last?.point, CGPoint(x: 0, y: 199))
    }

    func testReturnWithoutACrosshairSelectsTheCentre() async throws {
        let state = try await openedState()
        state.selectAtCrosshair(mode: .replace)
        try await waitFor { !state.isSelecting }
        XCTAssertEqual(fake.clicks.last?.point, CGPoint(x: 150, y: 100))
    }

    func testOpeningHidesTheCrosshair() async throws {
        let state = try await openedState()
        state.moveCrosshair(across: 0, down: 1, large: false)
        let key = state.imageKey
        state.open(try png("next.png"))
        try await waitFor { state.imageKey != key }
        XCTAssertNil(state.crosshair)
    }

    // MARK: - Select subject

    func testSelectSubjectClicksTheFoundPoint() async throws {
        let state = try await openedState(subject: { image in CGPoint(x: image.width / 3, y: image.height / 4) })
        state.addStroke(stroke)
        state.selectSubject()
        try await waitFor { self.fake.clicks.count == 1 && !state.isSelecting }
        XCTAssertEqual(fake.clicks.first?.point, CGPoint(x: 100, y: 50))
        XCTAssertEqual(state.maskLayers, [.region(try Self.region(), erases: false)], "a new selection")
    }

    // MARK: - Banner and copy

    func testTheSelectBannerShowsOnlyForTheSelectTool() async throws {
        let state = try await openedState()
        state.setAvailability([.select: .unavailable(.notAvailableYet)])
        XCTAssertFalse(state.showsSelectBanner, "the brush is chosen")
        state.maskTool = .select
        XCTAssertTrue(state.showsSelectBanner)
        state.setAvailability([.select: .unavailable(.notAvailableYet), .replace: .unavailable(.notAvailableYet)])
        XCTAssertFalse(state.showsSelectBanner, "Replace's own banner wins")
        state.setAvailability([:])
        XCTAssertFalse(state.showsSelectBanner)
        state.setAvailability([.select: .unavailable(.notAvailableYet)])
        state.editTask = .instruct
        XCTAssertFalse(state.showsSelectBanner, "no mask in Instruct")
    }

    func testTheAnnouncementRoundsTheCoverage() {
        XCTAssertEqual(StudioState.selectAnnouncement(coverage: 0.123), "Selected about 12 % of the image.")
        XCTAssertEqual(StudioState.selectAnnouncement(coverage: 0.006), "Selected about 1 % of the image.")
        XCTAssertEqual(StudioState.selectAnnouncement(coverage: 0.004), "Selected less than 1 % of the image.")
    }

    func testTheSelectToolsHelpNamesTheDownload() {
        XCTAssertEqual(StudioState.unavailableHelp(.select), "Needs a download: SAM 2.1 Tiny")
    }

    // MARK: - UI state

    func testAWarmUpShowsAsPreparing() async throws {
        fake.holdsWarmUps = true
        let state = try await openedState(tool: .select)
        try await waitFor { self.fake.warmUps.count == 1 }
        XCTAssertTrue(state.isPreparingSelection)
        XCTAssertTrue(state.canSelect, "a click waits behind the warm-up, it isn't refused")
        state.cancelWarmUp()
        XCTAssertFalse(state.isPreparingSelection)
    }

    func testAClickClearsTheLastAnnouncement() async throws {
        let state = try await openedState()
        try await click(state)
        XCTAssertNotNil(state.selectAnnouncement)
        fake.holdsClicks = true
        state.select(at: CGPoint(x: 5, y: 5), mode: .add)
        XCTAssertNil(state.selectAnnouncement, "the same text again is announced again")
        try await waitFor { self.fake.clicks.count == 2 }
        fake.release()
        try await waitFor { !state.isSelecting }
    }

    func testTheCanvasValueForTheSelectTool() async throws {
        let state = try await openedState(tool: .select)
        XCTAssertEqual(state.selectCanvasValue, "Select tool. Nothing selected yet.")
        state.moveCrosshair(across: 0, down: 0, large: false)
        state.moveCrosshair(across: -5, down: 1, large: false)
        try await click(state)
        let coverage = Int((try Self.region().coverage * 100).rounded())
        XCTAssertEqual(state.selectCanvasValue,
                       "Select tool. Crosshair at 40 % across, 52 % down. Selection covers about \(coverage) % of the image.")
        state.addStroke(stroke)
        XCTAssertEqual(state.selectCanvasValue, "Select tool. Crosshair at 40 % across, 52 % down. The mask has 2 parts.")
    }
}
