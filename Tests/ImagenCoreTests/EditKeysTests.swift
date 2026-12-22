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
            XCTAssertEqual(action(.selectTool, task: task), .toggleMaskTool)
            XCTAssertEqual(action(.undo, task: task), .undoMask)
        }
    }

    func testTypingInTheFieldKeepsItsKeys() {
        XCTAssertNil(action(.smaller, field: true))
        XCTAssertNil(action(.larger, field: true))
        XCTAssertNil(action(.eraser, field: true))
        XCTAssertNil(action(.selectTool, field: true))
        XCTAssertEqual(action(.undo, field: true), .undoText)
    }

    func testNoBrushOutsideTheMaskedEdits() {
        for (mode, task) in [(StudioState.Mode.create, ImageTask.replace), (.edit, .instruct), (.edit, .extend),
                            (.edit, .upscale)] {
            XCTAssertNil(action(.smaller, mode: mode, task: task))
            XCTAssertNil(action(.eraser, mode: mode, task: task))
            XCTAssertNil(action(.selectTool, mode: mode, task: task))
            XCTAssertEqual(action(.undo, mode: mode, task: task), .undoText, "⌘Z keeps its usual meaning")
        }
    }

    func testNoBrushWhileRunning() {
        XCTAssertNil(action(.larger, running: true))
        XCTAssertNil(action(.selectTool, running: true))
        XCTAssertEqual(action(.undo, running: true), .undoText)
    }

    // MARK: - Typed keys

    func testBracketsTypedWithOptionCount() {
        // Swedish, German and other ISO layouts type [ and ] with ⌥ (Swedish: ⌥8, ⌥9).
        XCTAssertEqual(EditKey(characters: "[", modifiers: .option), .smaller)
        XCTAssertEqual(EditKey(characters: "]", modifiers: .option), .larger)
        XCTAssertEqual(EditKey(characters: "]", modifiers: [.option, .shift]), .larger)
        XCTAssertEqual(EditKey(characters: "[", modifiers: []), .smaller)
        XCTAssertEqual(EditKey(characters: "e", modifiers: []), .eraser)
        XCTAssertEqual(EditKey(characters: "E", modifiers: .shift), .eraser)
        XCTAssertEqual(EditKey(characters: "s", modifiers: []), .selectTool)
        XCTAssertEqual(EditKey(characters: "S", modifiers: .shift), .selectTool)
        XCTAssertNil(EditKey(characters: "s", modifiers: .command), "⌘S is a shortcut")
    }

    func testCommandAndControlAreNotBrushKeys() {
        XCTAssertNil(EditKey(characters: "[", modifiers: .command))
        XCTAssertNil(EditKey(characters: "]", modifiers: [.command, .option]))
        XCTAssertNil(EditKey(characters: "e", modifiers: .control))
        XCTAssertNil(EditKey(characters: "x", modifiers: []))
        XCTAssertNil(EditKey(characters: "", modifiers: []))
    }

    // MARK: - The Undo menu item

    private func undo(window: Bool = true, field: Bool = false, canUndoText: Bool = false, mode: StudioState.Mode = .edit,
                      task: ImageTask = .replace, running: Bool = false, strokes: Bool = true,
                      title: String = "Undo Brush Stroke") -> UndoCommand {
        EditKeys.undo(UndoState(inStudioWindow: window, fieldFocused: field, canUndoText: canUndoText, mode: mode,
                                editTask: task, isRunning: running, canUndoMask: strokes, undoTitle: title))
    }

    func testUndoNamesTheMaskChangeItUndoes() {
        XCTAssertEqual(undo(), UndoCommand(action: .undoMask, title: "Undo Brush Stroke", isEnabled: true))
        XCTAssertEqual(undo(title: "Undo Selection"), UndoCommand(action: .undoMask, title: "Undo Selection",
                                                                  isEnabled: true))
        XCTAssertEqual(undo(title: "Undo Clear").title, "Undo Clear")
    }

    func testUndoFallsBackToTheUsualUndo() {
        let usual = UndoCommand(action: .undoText, title: "Undo", isEnabled: true)
        XCTAssertEqual(undo(field: true, canUndoText: true), usual, "typing in the field")
        XCTAssertEqual(undo(window: false, canUndoText: true), usual, "another window is key")
        XCTAssertEqual(undo(canUndoText: true, strokes: false), usual, "no strokes to undo")
        XCTAssertEqual(undo(canUndoText: true, mode: .create), usual)
        XCTAssertEqual(undo(canUndoText: true, task: .instruct), usual)
        XCTAssertEqual(undo(canUndoText: true, running: true), usual)
    }

    func testUndoIsDisabledWithNothingToUndo() {
        XCTAssertEqual(undo(strokes: false), UndoCommand(action: .undoText, title: "Undo", isEnabled: false))
        XCTAssertFalse(undo(window: false).isEnabled, "no responder that can undo")
    }

    func testUndoStaysEnabledInAFocusedField() {
        // The field's undo manager can report "nothing to undo" one event behind the typing, so a focused field keeps
        // Undo enabled and lets the field decide.
        XCTAssertEqual(undo(field: true), UndoCommand(action: .undoText, title: "Undo", isEnabled: true))
        XCTAssertTrue(undo(window: false, field: true).isEnabled)
    }
}
