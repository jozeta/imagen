/// One change to the Replace/Remove mask, applied in order: a brush stroke, or a selected region (click-to-select) that
/// paints or, with `erases`, takes away.
public enum MaskLayer: Equatable, Sendable {
    case stroke(BrushStroke)
    case region(RegionMask, erases: Bool)

    /// Adds to the mask (rather than taking away).
    public var paints: Bool {
        switch self {
        case let .stroke(stroke): return !stroke.erases
        case let .region(_, erases): return !erases
        }
    }

    /// The brush stroke, for a stroke layer.
    public var stroke: BrushStroke? {
        if case let .stroke(stroke) = self { return stroke }
        return nil
    }
}
