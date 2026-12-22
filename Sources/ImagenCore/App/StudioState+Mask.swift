import CoreGraphics
import Foundation

/// The mask on the Edit screen: brush strokes, and one undo stack for every change (strokes, clicks, Next outline,
/// Clear).
public extension StudioState {
    func addStroke(_ stroke: BrushStroke) {
        guard !stroke.points.isEmpty else { return }
        changeMask(.stroke) { $0.append(.stroke(stroke)) }
        dismissMessage()
    }

    /// `[` and `]`: about a tenth of the current size (at least 5 pixels), held within `brushRadii`.
    func adjustBrush(larger: Bool) {
        let step = max(5, (brushRadius / 10).rounded())
        brushRadius += larger ? step : -step
    }

    /// ⌘Z: the mask as it was before the last change.
    func undoMask() {
        guard let last = maskUndo.popLast() else { return }
        maskLayers = last.layers
    }

    /// Clears the mask; undoable. An empty mask stays as it is (nothing to undo).
    func clearMask() {
        guard !maskLayers.isEmpty else { return }
        changeMask(.clear) { $0 = [] }
    }

    var canUndoMask: Bool { !maskUndo.isEmpty }

    /// The Undo item's title for the last mask change; nil when there is none.
    var undoMaskTitle: String? {
        switch maskUndo.last?.change {
        case .stroke?: return "Undo Brush Stroke"
        case .selection?: return "Undo Selection"
        case .clear?: return "Undo Clear"
        case nil: return nil
        }
    }
}

extension StudioState {
    /// Changes the mask, keeping the layers before it for ⌘Z (the oldest change goes past `maskUndoLimit`).
    func changeMask(_ change: MaskChange, _ body: (inout [MaskLayer]) -> Void) {
        maskUndo.append((maskLayers, change))
        if maskUndo.count > Self.maskUndoLimit { maskUndo.removeFirst(maskUndo.count - Self.maskUndoLimit) }
        body(&maskLayers)
    }
}
