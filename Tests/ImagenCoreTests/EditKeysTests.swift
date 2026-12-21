import XCTest
@testable import ImagenCore

final class EditKeysTests: XCTestCase {
    private func action(_ key: EditKey, field: Bool = false, mode: StudioState.Mode = .edit, task: ImageTask = .replace,
                        running: Bool = false) -> EditKeyAction? {
        EditKeys.action(for: key, fieldFocused: field, mode: mode, editTask: task, isRunning: running)
    }

    func testBrushKeysInReplaceAndRemove() {
        for task in [ImageTask.replace, .remove] {
            XCTAssertEqual(action(.smaller, task: task), .smallerBrush)
            XCTAssertEqual(action(.larger, task: task), .largerBrush)
            XCTAssertEqual(action(.eraser, task: task), .toggleEraser)
            XCTAssertEqual(action(.undo, task: task), .undoStroke)
        }
    }

    func testTypingInTheFieldKeepsItsKeys() {
        XCTAssertNil(action(.smaller, field: true))
        XCTAssertNil(action(.larger, field: true))
        XCTAssertNil(action(.eraser, field: true))
        XCTAssertEqual(action(.undo, field: true), .undoText)
    }

    func testNoBrushOutsideTheMaskedEdits() {
        for (mode, task) in [(StudioState.Mode.create, ImageTask.replace), (.edit, .instruct)] {
            XCTAssertNil(action(.smaller, mode: mode, task: task))
            XCTAssertNil(action(.eraser, mode: mode, task: task))
            XCTAssertEqual(action(.undo, mode: mode, task: task), .undoText, "⌘Z keeps its usual meaning")
        }
    }

    func testNoBrushWhileRunning() {
        XCTAssertNil(action(.larger, running: true))
        XCTAssertEqual(action(.undo, running: true), .undoText)
    }
}
