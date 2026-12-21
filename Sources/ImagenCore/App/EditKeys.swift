/// The Edit screen's keys: `[` and `]` (brush size), `E` (brush or eraser) and ⌘Z (undo).
public enum EditKey: Sendable {
    case smaller, larger, eraser, undo
}

public enum EditKeyAction: Equatable, Sendable {
    case smallerBrush, largerBrush, toggleEraser, undoStroke
    /// ⌘Z's usual meaning: the focused text field's (or the app's) own undo.
    case undoText
}

/// Which action a key does in a state. The brush keys only work on the masked edits (Replace, Remove), not while a
/// job runs, and never while a text field has focus, where typing stays typing; ⌘Z undoes a stroke there and
/// otherwise keeps its usual meaning.
public enum EditKeys {
    public static func action(for key: EditKey, fieldFocused: Bool, mode: StudioState.Mode, editTask: ImageTask,
                              isRunning: Bool) -> EditKeyAction? {
        let brushing = !fieldFocused && mode == .edit && !isRunning && (editTask == .replace || editTask == .remove)
        switch key {
        case .undo: return brushing ? .undoStroke : .undoText
        case .smaller: return brushing ? .smallerBrush : nil
        case .larger: return brushing ? .largerBrush : nil
        case .eraser: return brushing ? .toggleEraser : nil
        }
    }
}
