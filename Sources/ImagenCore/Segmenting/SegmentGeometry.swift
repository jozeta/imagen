import CoreGraphics

/// SAM's frames: the encoder sees the image stretched (not letterboxed) to 1024 × 1024, and the decoder answers with
/// 256 × 256 logits over the same stretched frame, so x and y scale apart.
public enum SegmentGeometry {
    /// The encoder's input side and the prompt points' frame.
    public static let encoderSide = 1024
    /// The side of the decoder's low-resolution logits.
    public static let logitSide = 256

    /// A click in image pixels (top-left origin) as SAM's prompt point: (x · 1024 / W, y · 1024 / H), clamped to the
    /// frame.
    public static func promptPoint(_ point: CGPoint, imageSize: CGSize) -> CGPoint {
        let side = CGFloat(encoderSide)
        return CGPoint(x: clamp(point.x * side / max(imageSize.width, 1), side),
                       y: clamp(point.y * side / max(imageSize.height, 1), side))
    }

    /// The logit cell a click falls in (column, row), clamped to the grid.
    public static func logitCell(_ point: CGPoint, imageSize: CGSize) -> (column: Int, row: Int) {
        let side = CGFloat(logitSide)
        let column = Int(clamp(point.x * side / max(imageSize.width, 1), side - 1).rounded(.down))
        let row = Int(clamp(point.y * side / max(imageSize.height, 1), side - 1).rounded(.down))
        return (column, row)
    }

    private static func clamp(_ value: CGFloat, _ upper: CGFloat) -> CGFloat {
        value.isFinite ? min(max(value, 0), upper) : 0
    }
}
