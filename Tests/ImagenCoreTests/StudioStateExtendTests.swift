import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Extend in the studio: the layouts an image allows, starting a job, and what the result and history show.
@MainActor
final class StudioStateExtendTests: XCTestCase {
    private var images: ImageFixtures!

    override func setUpWithError() throws {
        images = try ImageFixtures()
    }

    override func tearDown() {
        images.remove()
    }

    private func png(_ width: Int, _ height: Int, name: String = "photo.png") throws -> URL {
        try images.write(images.solid(width: width, height: height), as: .png, name: name)
    }

    private func opened(_ width: Int, _ height: Int, fake: FakeJob? = nil) async throws -> StudioState {
        let state = StudioState(run: (fake ?? FakeJob()).runner)
        state.open(try png(width, height))
        try await waitFor { state.source?.width == width }
        state.editTask = .extend
        return state
    }

    private func reasons(_ state: StudioState) -> [ExtendLayout: ExtendUnavailable?] {
        Dictionary(uniqueKeysWithValues: state.extendLayouts.map { ($0.layout, $0.unavailable) })
    }

    func testSwitchingToExtendKeepsTheTextAndTheMask() async throws {
        let state = try await opened(300, 300)
        state.editTask = .replace
        state.editPrompt = "a beach"
        let stroke = BrushStroke(points: [CGPoint(x: 10, y: 10)], radius: 5, erases: false)
        state.addStroke(stroke)
        state.editTask = .extend
        XCTAssertEqual(state.editPrompt, "a beach")
        XCTAssertEqual(state.strokes, [stroke])
        XCTAssertEqual(state.currentFeature, .extend)
    }

    func testTheLayoutsFollowTheImagesShape() async throws {
        let square = try await opened(300, 300)
        XCTAssertEqual(square.extendLayouts.map(\.layout), ExtendLayout.allCases)
        XCTAssertEqual(reasons(square)[.square], .some(.alreadyThatShape))
        XCTAssertEqual(reasons(square)[.wider], .some(nil))
        XCTAssertEqual(square.extendLayout, .wider, "the first enabled one")

        let wide = try await opened(320, 180)
        XCTAssertEqual(reasons(wide)[.wider], .some(.alreadyThatShape))
        XCTAssertEqual(wide.extendLayout, .taller)

        let panorama = try await opened(2000, 200)
        XCTAssertEqual(reasons(panorama)[.taller], .some(.imageTooThin))
        XCTAssertEqual(reasons(panorama)[.zoomOut], .some(.canvasTooThin))
        XCTAssertEqual(panorama.extendLayout, .square)
    }

    func testADisabledLayoutCantBeChosen() async throws {
        let state = try await opened(300, 300)
        state.chooseExtendLayout(.square)
        XCTAssertEqual(state.extendLayout, .wider)
        state.chooseExtendLayout(.zoomOut)
        XCTAssertEqual(state.extendLayout, .zoomOut)
    }

    func testATierChangeKeepsAChoiceThatStillFitsAndReplacesOneThatDoesnt() async throws {
        let state = try await opened(1500, 500)
        state.setExtendSide(1536)
        state.chooseExtendLayout(.zoomOut)
        XCTAssertEqual(state.extendLayout, .zoomOut)
        state.setExtendSide(2048)
        XCTAssertEqual(state.extendLayout, .zoomOut, "still fits")
        state.setExtendSide(768)
        XCTAssertEqual(reasons(state)[.zoomOut], .some(.canvasTooThin))
        XCTAssertEqual(state.extendLayout, .taller)
    }

    func testExtendRunsWithoutTextAndSendsTheLayout() async throws {
        let fake = FakeJob()
        let state = try await opened(300, 300, fake: fake)
        state.mode = .edit
        state.editPrompt = "  "
        XCTAssertTrue(state.canEdit, "the description is optional")

        state.edit()

        try await waitFor { fake.started }
        let request = try XCTUnwrap(fake.requests.first)
        XCTAssertEqual(request.task, .extend)
        XCTAssertEqual(request.layout, .wider)
        XCTAssertEqual(request.strokes, [])
        XCTAssertEqual(request.source?.width, 300)
        XCTAssertEqual(state.shownPrompt, "Extended to 16:9")
        fake.fail(JobError.cancelled)
        try await waitFor { !state.isRunning }

        state.editPrompt = "a pier at dusk"
        state.chooseExtendLayout(.zoomOut)
        state.edit()
        try await waitFor { fake.count == 2 && fake.started }
        XCTAssertEqual(fake.requests[1].prompt, "a pier at dusk")
        XCTAssertEqual(fake.requests[1].layout, .zoomOut)
        XCTAssertEqual(state.shownPrompt, "a pier at dusk")
        fake.fail(JobError.cancelled)
    }

    func testNoEnabledLayoutMeansNoExtend() async throws {
        let state = try await opened(63, 63)
        state.mode = .edit
        XCTAssertNil(state.extendLayout)
        XCTAssertFalse(state.canEdit)
    }

    func testAKeptResultBecomesTheImageAndItsLayoutsAreWorkedOutAgain() async throws {
        let fake = FakeJob()
        let state = try await opened(300, 300, fake: fake)
        state.mode = .edit
        state.edit()
        try await waitFor { fake.started }
        let result = try png(534, 300, name: "result.png")
        fake.succeed(result)
        try await waitFor { state.editResult == result }

        state.useResultAsSource()

        try await waitFor { state.source?.width == 534 }
        XCTAssertEqual(state.editTask, .extend)
        XCTAssertEqual(reasons(state)[.wider], .some(.alreadyThatShape))
        XCTAssertEqual(state.extendLayout, .taller)
    }

    func testThePreviewAndTheSizeNote() async throws {
        let state = try await opened(1024, 1024)
        state.setExtendSide(1024)
        let geometry = try ExtendGeometry.plan(source: CGSize(width: 1024, height: 1024), layout: .wider, side: 1024).get()
        XCTAssertEqual(state.extendPreviewSize, geometry.finalSize)
        XCTAssertEqual(state.extendNote, "Will be made at 1024 × 576, then scaled to your image.")
        state.editTask = .replace
        XCTAssertNil(state.extendNote)
    }

    func testHistoryLabels() {
        func item(_ task: ImageTask, _ prompt: String, _ layout: ExtendLayout? = nil) -> HistoryItem {
            HistoryItem(file: URL(fileURLWithPath: "/tmp/x.png"), date: Date(), task: task, style: .standard,
                        prompt: prompt, variantID: "", seed: 0, width: 1, height: 1, layout: layout)
        }
        XCTAssertEqual(StudioState.historyLabel(item(.extend, "", .wider)), "Extended to 16:9")
        XCTAssertEqual(StudioState.historyLabel(item(.extend, "", .taller)), "Extended to 9:16")
        XCTAssertEqual(StudioState.historyLabel(item(.extend, "", .square)), "Extended to a square")
        XCTAssertEqual(StudioState.historyLabel(item(.extend, "", .zoomOut)), "Zoomed out")
        XCTAssertEqual(StudioState.historyLabel(item(.extend, "")), "Extended")
        XCTAssertEqual(StudioState.historyLabel(item(.extend, "a pier", .wider)), "a pier")
        XCTAssertEqual(StudioState.historyLabel(item(.remove, "")), "Image")
    }

    func testADisabledLayoutSaysWhy() {
        XCTAssertEqual(StudioState.extendUnavailableHelp(.wider, reason: .alreadyThatShape),
                       "This image is already 16:9 or wider.")
        XCTAssertEqual(StudioState.extendUnavailableHelp(.taller, reason: .alreadyThatShape),
                       "This image is already 9:16 or taller.")
        XCTAssertEqual(StudioState.extendUnavailableHelp(.square, reason: .alreadyThatShape),
                       "This image is already square.")
        XCTAssertEqual(StudioState.extendUnavailableHelp(.taller, reason: .imageTooThin),
                       "This image is too wide and thin to grow this way.")
        XCTAssertEqual(StudioState.extendUnavailableHelp(.wider, reason: .imageTooThin),
                       "This image is too tall and thin to grow this way.")
        XCTAssertEqual(StudioState.extendUnavailableHelp(.zoomOut, reason: .imageTooThin),
                       "This image is too thin to grow this way.")
        XCTAssertEqual(StudioState.extendUnavailableHelp(.zoomOut, reason: .canvasTooThin),
                       "This image is too long and narrow to zoom out at this Mac's image size.")
        XCTAssertEqual(StudioState.extendUnavailableHelp(.zoomOut, reason: .imageTooSmall),
                       "This image is too small to extend: it needs at least 64 pixels on each side.")
        XCTAssertEqual(StudioState.extendGrowthLabel(CGSize(width: 1820, height: 1024)),
                       "The image will grow to 1820 × 1024.")
    }
}
