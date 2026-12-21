/// The work-size table of the Global Constraints, in one place: which variant a tier prefers and the largest side
/// (of the ~square pixel budget) it may work at. Styles that carry lettering (`Style.carriesLettering`: Text, Logo / icon,
/// Sticker, Poster) create at 1024 at most, because larger sizes garble lettering.
public enum WorkSizes {
    /// Variant IDs, smallest → largest.
    public static let variantLadder = [q4ID, q8ID, bf16ID]

    private static let q4ID = "flux2-klein-4b-q4"
    private static let q8ID = "flux2-klein-4b-q8"
    private static let bf16ID = "flux2-klein-4b-bf16"

    /// The variant a tier prefers; nil for `.unsupported`.
    public static func preferredVariantID(tier: MemoryTier) -> String? {
        switch tier {
        case .unsupported: return nil
        case .small: return q4ID
        case .medium: return q8ID
        case .large, .xlarge: return bf16ID
        }
    }

    /// The maximum side for a kind and style on a tier; nil for `.unsupported`.
    public static func maxSide(tier: MemoryTier, kind: WorkKind, style: Style) -> Int? {
        switch (tier, kind) {
        case (.unsupported, _): return nil
        case (.small, _): return 768
        case (.medium, _): return 1024
        case (.large, .create): return style.carriesLettering ? 1024 : 1536
        case (.xlarge, .create): return style.carriesLettering ? 1024 : 2048
        case (.large, _): return 1024
        case (.xlarge, .replace), (.xlarge, .instruct): return 1536
        }
    }
}

/// What to run for a request: the preferred variant, the smaller ones to fall back to (largest → smallest),
/// the kind of work and the largest work-size side.
public struct Selection: Equatable, Sendable {
    public let preferred: ModelVariant
    public let fallbacks: [ModelVariant]
    public let kind: WorkKind
    public let maxSide: Int
}

public enum SelectionError: Error, Equatable {
    case unsupportedMac
    case featureUnavailable(ImageTask)
}

public enum ModelSelector {
    /// (style, task, memory tier) → variant, fallbacks, work kind and maximum side. Variants missing from the
    /// catalog or not supporting the task are skipped; when none remains the feature is unavailable. `kind` is the
    /// task's own unless given (`JobRequest.workKind`: Remove by name runs as an instruct edit).
    public static func select(style: Style, task: ImageTask, kind: WorkKind? = nil, tier: MemoryTier,
                              catalog: ModelCatalog) throws -> Selection {
        let kind = kind ?? task.workKind
        guard let preferredID = WorkSizes.preferredVariantID(tier: tier),
              let top = WorkSizes.variantLadder.firstIndex(of: preferredID),
              let maxSide = WorkSizes.maxSide(tier: tier, kind: kind, style: style) else {
            throw SelectionError.unsupportedMac
        }
        let usable = WorkSizes.variantLadder[...top].reversed().compactMap { id in
            catalog.variant(id: id).flatMap { $0.tasks.contains(task) ? $0 : nil }
        }
        guard let preferred = usable.first else { throw SelectionError.featureUnavailable(task) }
        return Selection(preferred: preferred, fallbacks: Array(usable.dropFirst()),
                         kind: kind, maxSide: maxSide)
    }
}
