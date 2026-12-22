import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Upscale in the studio: the factors an image allows, starting a job, and what the result and history show.
@MainActor
final class StudioStateUpscaleTests: XCTestCase {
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
        state.editTask = .upscale
        return state
    }

    private func reasons(_ state: StudioState) -> [UpscaleFactor: UpscaleUnavailable?] {
        Dictionary(uniqueKeysWithValues: state.upscaleFactors.map { ($0.factor, $0.unavailable) })
    }

    func testTheFactorsFollowTheImagesSize() async throws {
        let small = try await opened(1000, 1000)
        XCTAssertEqual(small.upscaleFactors.map(\.factor), [.x2, .x4])
        XCTAssertEqual(reasons(small)[.x2], .some(nil))
        XCTAssertEqual(reasons(small)[.x4], .some(nil))
        XCTAssertEqual(small.upscaleFactor, .x2, "the first allowed one")
        XCTAssertEqual(small.upscaleNote, "Will be 2000 × 2000.")
        small.chooseUpscaleFactor(.x4)
        XCTAssertEqual(small.upscaleNote, "Will be 4000 × 4000.")

        let large = try await opened(4000, 4000)
        XCTAssertEqual(reasons(large)[.x2], .some(nil), "exactly 64 megapixels")
        XCTAssertEqual(reasons(large)[.x4], .some(.tooLarge))

        let over = try await opened(4001, 4000)
        XCTAssertEqual(reasons(over)[.x2], .some(.tooLarge))
        XCTAssertNil(over.upscaleFactor)
        XCTAssertNil(over.upscaleNote)
        over.mode = .edit
        XCTAssertFalse(over.canEdit)
    }

    func testNoFactorsWithoutAnImage() {
        let state = StudioState(run: FakeJob().runner)
        state.editTask = .upscale
        XCTAssertTrue(state.upscaleFactors.isEmpty)
        XCTAssertNil(state.upscaleNote)
    }

    func testADisabledFactorCantBeChosen() async throws {
        let state = try await opened(4000, 4000)
        state.chooseUpscaleFactor(.x4)
        XCTAssertEqual(state.upscaleFactor, .x2)
    }

    func testUpscaleRunsWithoutTextAndSendsTheFactor() async throws {
        let fake = FakeJob()
        let state = try await opened(300, 200, fake: fake)
        state.mode = .edit
        state.editPrompt = "ignored here"
        XCTAssertEqual(state.currentFeature, .upscale)
        XCTAssertTrue(state.canEdit)
        state.chooseUpscaleFactor(.x4)

        state.edit()

        try await waitFor { fake.started }
        let request = try XCTUnwrap(fake.requests.first)
        XCTAssertEqual(request.task, .upscale)
        XCTAssertEqual(request.upscaleFactor, .x4)
        XCTAssertEqual(request.prompt, "")
        XCTAssertEqual(request.strokes, [])
        XCTAssertNil(request.removeTarget)
        XCTAssertEqual(request.source?.width, 300)
        XCTAssertEqual(state.shownPrompt, "Upscaled ×4")
        XCTAssertEqual(state.editPrompt, "ignored here", "the text stays for the other edits")
        fake.fail(JobError.cancelled)
    }

    func testUpscaleNeedsTheModel() async throws {
        let state = try await opened(300, 200)
        state.mode = .edit
        let model = ModelCatalog.bundled.variant(id: "realesrgan-x4plus")!
        state.setAvailability([.upscale: .unavailable(.noModel(recommended: model))])
        XCTAssertFalse(state.canEdit)
        XCTAssertEqual(StudioState.unavailableMessage(.upscale, reason: .noModel(recommended: model),
                                                      downloadBytes: 67_000_000),
                       "Upscale needs an upscaling model. Download Real-ESRGAN x4plus, 67 MB, recommended for this "
                           + "Mac, to turn it on.")
    }

    func testSwitchingToUpscaleAndBackKeepsTheTextAndTheMask() async throws {
        let state = try await opened(300, 300)
        state.editTask = .replace
        state.editPrompt = "a beach"
        let stroke = BrushStroke(points: [CGPoint(x: 10, y: 10)], radius: 5, erases: false)
        state.addStroke(stroke)
        state.editTask = .upscale
        state.editTask = .replace
        XCTAssertEqual(state.editPrompt, "a beach")
        XCTAssertEqual(state.strokes, [stroke])
    }

    func testAKeptResultIsJudgedAgain() async throws {
        let fake = FakeJob()
        let state = try await opened(500, 500, fake: fake)
        state.mode = .edit
        state.chooseUpscaleFactor(.x4)
        state.edit()
        try await waitFor { fake.started }
        let result = try png(2000, 2000, name: "result.png")
        fake.succeed(result)
        try await waitFor { state.editResult == result }

        state.useResultAsSource()

        try await waitFor { state.source?.width == 2000 }
        XCTAssertEqual(state.editTask, .upscale)
        XCTAssertEqual(reasons(state)[.x2], .some(nil))
        XCTAssertEqual(reasons(state)[.x4], .some(nil), "2000² × 16 is exactly 64 megapixels")
        XCTAssertEqual(state.upscaleFactor, .x2, "a new image starts at the first factor")

        let larger = try png(4500, 4500, name: "larger.png")
        state.open(larger)
        try await waitFor { state.source?.width == 4500 }
        XCTAssertEqual(reasons(state)[.x2], .some(.tooLarge))
        XCTAssertEqual(reasons(state)[.x4], .some(.tooLarge))
        XCTAssertNil(state.upscaleFactor)
        XCTAssertFalse(state.canEdit)
    }

    func testHistoryLabelsAndHelp() {
        func item(_ prompt: String, _ factor: UpscaleFactor?) -> HistoryItem {
            HistoryItem(file: URL(fileURLWithPath: "/tmp/x.png"), date: Date(), task: .upscale, style: .standard,
                        prompt: prompt, variantID: "", seed: 0, width: 1, height: 1, upscaleFactor: factor)
        }
        XCTAssertEqual(StudioState.historyLabel(item("", .x4)), "Upscaled ×4")
        XCTAssertEqual(StudioState.historyLabel(item("", .x2)), "Upscaled ×2")
        XCTAssertEqual(StudioState.historyLabel(item("", nil)), "Upscaled")
        XCTAssertEqual(StudioState.upscaledCaption(.x2), "Upscaled ×2")
        XCTAssertEqual(StudioState.upscaleUnavailableHelp(.tooLarge), "The result would be over 64 megapixels.")
    }
}
