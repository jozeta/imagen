import XCTest
@testable import ImagenCore

/// Switching between Replace, Remove, Instruct, Extend and Upscale starts with an empty text field: a description
/// written for one edit means something else in the next.
@MainActor
final class StudioStateSwitchTests: XCTestCase {
    func testSwitchingTheEditClearsItsText() {
        let state = StudioState(run: FakeJob().runner)
        state.editTask = .replace
        state.editPrompt = "a hair dryer"
        state.editTask = .instruct
        XCTAssertEqual(state.editPrompt, "")
        state.editPrompt = "make it night"
        state.editTask = .instruct
        XCTAssertEqual(state.editPrompt, "make it night", "choosing the same edit again keeps it")
        state.editTask = .extend
        XCTAssertEqual(state.editPrompt, "")
    }
}
