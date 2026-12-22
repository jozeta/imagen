import Foundation
import XCTest
@testable import ImagenCore

/// Choosing a history thumbnail shows the image and puts its description and style back in Generate Image.
@MainActor
final class HistoryShowTests: XCTestCase {
    private let output = URL(fileURLWithPath: "/tmp/imagen-tests/2026-12-22 18.45.00.png")

    private func item(_ task: ImageTask = .create, style: Style = .cartoon, prompt: String = "a black dog",
                      original: String? = nil) -> HistoryItem {
        HistoryItem(file: output, date: Date(), task: task, style: style, prompt: prompt, variantID: "", seed: 1,
                    width: 1024, height: 1024, originalPrompt: original)
    }

    func testShowingAnImagePutsItsDescriptionAndStyleBack() {
        let state = StudioState(run: FakeJob().runner)
        state.prompt = "my own text"
        state.show(item())
        XCTAssertEqual(state.prompt, "a black dog")
        XCTAssertEqual(state.style, .cartoon)
        XCTAssertEqual(state.phase, .done(output))
    }

    /// Text the user typed isn't lost: ⌘Z ("Back to your text") brings it back.
    func testTheUsersOwnTextComesBack() {
        let state = StudioState(run: FakeJob().runner)
        state.prompt = "my long draft"
        state.show(item())
        XCTAssertTrue(state.canUndoImprove)
        state.undoImprove()
        XCTAssertEqual(state.prompt, "my long draft")
    }

    /// The shown image's settings come back whole, as Use again: references it wasn't made with go, and a late load
    /// from an earlier Use again can't land.
    func testReferencesFollowTheShownImage() throws {
        let images = try ImageFixtures()
        defer { images.remove() }
        let state = StudioState(run: FakeJob().runner)
        state.references = [StudioState.ReferenceImage(image: images.solid(width: 64, height: 64), name: "mine.png")]
        let generation = state.referenceGeneration
        state.show(item())
        XCTAssertTrue(state.references.isEmpty)
        XCTAssertNotEqual(state.referenceGeneration, generation)
    }

    /// An improved description keeps ⌘Z to the user's own text, as Use again does.
    func testAnImprovedDescriptionKeepsTheWayBack() {
        let state = StudioState(run: FakeJob().runner)
        state.show(item(prompt: "a black dog, detailed", original: "a dog"))
        XCTAssertTrue(state.canUndoImprove)
    }

    /// An edit's text isn't a description for Generate Image: the field and style stay as they are.
    func testAnEditLeavesTheFieldAlone() {
        let state = StudioState(run: FakeJob().runner)
        state.prompt = "my own text"
        state.show(item(.replace, prompt: "a red hat"))
        XCTAssertEqual(state.prompt, "my own text")
        XCTAssertEqual(state.style, .defaultStyle)
    }

    /// An Adult image with Adult content off shows its description with the default style, and says so.
    func testAnAdultImageWithAdultContentOff() {
        let state = StudioState(run: FakeJob().runner)
        state.show(item(style: .adultPhoto, prompt: "a woman on a beach"))
        XCTAssertEqual(state.prompt, "a woman on a beach")
        XCTAssertEqual(state.style, .defaultStyle)
        XCTAssertEqual(state.referenceMessage, StudioState.adultStylesOffNote)
    }
}
