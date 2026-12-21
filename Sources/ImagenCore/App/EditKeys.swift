/// The Edit screen's keys: `[` and `]` (brush size), `E` (brush or eraser) and ⌘Z (undo).
public enum EditKey: Sendable {
    case smaller, larger, eraser, undo

    /// The brush key a press typed, from its layout-resolved characters. ⌥ and ⇧ are allowed, because many keyboard
    /// layouts need them to type [ and ] (Swedish: ⌥8, ⌥9); presses with ⌘ or ⌃ are shortcuts, not brush keys.
    public init?(characters: String, modifiers: EditKeyModifiers) {
        guard modifiers.isDisjoint(with: [.command, .control]) else { return nil }
        switch characters {
        case "[": self = .smaller
        case "]": self = .larger
        case "e", "E": self = .eraser
        default: return nil
        }
    }
}

/// The modifier keys held during a press (SwiftUI's `EventModifiers`, kept out of this target).
public struct EditKeyModifiers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = EditKeyModifiers(rawValue: 1 << 0)
    public static let control = EditKeyModifiers(rawValue: 1 << 1)
    public static let option = EditKeyModifiers(rawValue: 1 << 2)
    public static let shift = EditKeyModifiers(rawValue: 1 << 3)
}

/// What the Undo item depends on: the key window and its focus (from AppKit) and the studio's state.
public struct UndoState: Sendable {
    public var inStudioWindow: Bool
    public var fieldFocused: Bool
    /// The focused responder's undo manager can undo.
    public var canUndoText: Bool
    public var mode: StudioState.Mode
    public var editTask: ImageTask
    public var isRunning: Bool
    public var hasStrokes: Bool

    public init(inStudioWindow: Bool, fieldFocused: Bool, canUndoText: Bool, mode: StudioState.Mode,
                editTask: ImageTask, isRunning: Bool, hasStrokes: Bool) {
        self.inStudioWindow = inStudioWindow
        self.fieldFocused = fieldFocused
        self.canUndoText = canUndoText
        self.mode = mode
        self.editTask = editTask
        self.isRunning = isRunning
        self.hasStrokes = hasStrokes
    }
}

/// The Edit menu's Undo item: what it does, its title, and whether it is enabled.
public struct UndoCommand: Equatable, Sendable {
    public let action: EditKeyAction
    public let title: String
    public let isEnabled: Bool

    public init(action: EditKeyAction, title: String, isEnabled: Bool) {
        self.action = action
        self.title = title
        self.isEnabled = isEnabled
    }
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

    /// The Undo item: "Undo Brush Stroke" when ⌘Z would undo a stroke in the studio window (the key window, with
    /// strokes to undo), otherwise the usual undo. That is always enabled in a focused text field (its undo manager can
    /// report "nothing to undo" one event behind the typing, so the field decides), and elsewhere only when the focused
    /// responder can undo.
    public static func undo(_ state: UndoState) -> UndoCommand {
        if state.inStudioWindow, state.hasStrokes,
           action(for: .undo, fieldFocused: state.fieldFocused, mode: state.mode, editTask: state.editTask,
                  isRunning: state.isRunning) == .undoStroke {
            return UndoCommand(action: .undoStroke, title: "Undo Brush Stroke", isEnabled: true)
        }
        return UndoCommand(action: .undoText, title: "Undo", isEnabled: state.fieldFocused || state.canUndoText)
    }
}
