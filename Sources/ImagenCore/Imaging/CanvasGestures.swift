/// How far a canvas gesture reaches: `enabled` (it and the gestures inside it) or `childrenOnly` (it is switched off,
/// the gestures inside it still work). There is deliberately no "switch everything off": the edit canvas attaches the
/// brush inside Select's click, and SwiftUI's `GestureMask.none` on the click would switch the brush off too.
public enum GestureReach: Equatable, Sendable {
    case enabled
    case childrenOnly
}

/// The edit canvas's two gestures: the brush's drag (attached first, so inside) and Select's click (outside it).
public enum CanvasGestures {
    public static func reach(brushes: Bool, selects: Bool) -> (brush: GestureReach, click: GestureReach) {
        (brushes ? .enabled : .childrenOnly, selects ? .enabled : .childrenOnly)
    }
}
