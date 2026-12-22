/// The work-size table of the Global Constraints, in one place: which variant a tier prefers and the largest side
/// (of the ~square pixel budget) it may work at. Styles that carry lettering (`Style.carriesLettering`: Text, Logo / icon,
/// Sticker, Poster) create at 1024 at most, because larger sizes garble lettering. Create with reference images works at
/// 768 / 1024 / 1024 / 1536 (small → extra large; post-M1 spike), and so does Extend, for every style (its work canvas's
/// long side; Extend spike). ✨ Improve makes no image, and Upscale has no work size (fixed tiles): side 0 on every tier.
///
/// Every other FLUX variant in the catalog (FLUX.2 Klein 9B) is a larger model outside the ladder: it needs a Hugging Face account,
/// so no tier recommends it, but a tier that lists it (`largerModelIDs`) prefers it over 4B once it is installed. A tier
/// lists it when that tier's memory covers its full-size Generate Image peak plus the guard's headroom (`listedTier`);
/// the memory it is meant for (`recommendedTier(for:)`, Settings → Models) also keeps `spreadMarginBytes` to spare.
public enum WorkSizes {
    /// Variant IDs, smallest → largest.
    public static let variantLadder = [q4ID, q8ID, bf16ID]

    private static let q4ID = "flux2-klein-4b-q4"
    private static let q8ID = "flux2-klein-4b-q8"
    private static let bf16ID = "flux2-klein-4b-bf16"

    /// The catalog's FLUX variants outside the ladder, in catalog order (smallest first).
    private static func largerModels(in catalog: ModelCatalog) -> [ModelVariant] {
        catalog.variants.filter { $0.engine == .flux2 && !variantLadder.contains($0.id) }
    }

    /// The larger models a tier prefers over the ladder when installed, best first.
    public static func largerModelIDs(tier: MemoryTier, catalog: ModelCatalog) -> [String] {
        largerModels(in: catalog).filter { listedTier(for: $0).map { $0 <= tier } ?? false }.reversed().map(\.id)
    }

    /// The larger models a tier doesn't list, smallest first: tried last, as a larger ladder variant is.
    static func unlistedLargerModelIDs(tier: MemoryTier, catalog: ModelCatalog) -> [String] {
        let listed = largerModelIDs(tier: tier, catalog: catalog)
        return largerModels(in: catalog).map(\.id).filter { !listed.contains($0) }
    }

    /// The variant a tier prefers; nil for `.unsupported`.
    public static func preferredVariantID(tier: MemoryTier) -> String? {
        switch tier {
        case .unsupported: return nil
        case .small: return q4ID
        case .medium: return q8ID
        case .large, .xlarge: return bf16ID
        }
    }

    /// The smallest tier that prefers the ladder variant: the memory it is meant for. Nil for any other ID.
    public static func recommendedTier(forVariantID id: String) -> MemoryTier? {
        MemoryTier.allCases.sorted().first { preferredVariantID(tier: $0) == id }
    }

    /// The largest run-to-run spread seen between two measurements of the same cell: FLUX.2 Klein 9B's create at 2048
    /// peaked at 41,294,613,408 and then 43,902,290,800 bytes (docs/superpowers/specs/2026-12-22-klein-9b.md). The memory
    /// a larger model is recommended for keeps this much to spare beyond its peak and the guard's headroom.
    public static let spreadMarginBytes: Int64 = 2_607_677_392

    /// The smallest tier that lists a variant: a ladder variant's tier, or for a larger model the smallest tier whose
    /// memory covers its Generate Image peak at that tier's full size plus the memory guard's headroom. From there the
    /// model is preferred once installed (and used whenever it fits at the full size). Nil when no tier does.
    public static func listedTier(for variant: ModelVariant) -> MemoryTier? {
        tier(for: variant, margin: 0)
    }

    /// The memory a variant is meant for (Settings → Models, the "needs more memory" warning): a ladder variant's tier,
    /// or for a larger model as `listedTier` with `spreadMarginBytes` to spare as well, so the recommendation doesn't
    /// hang on a run's luck. Nil when no tier does (or the peak is missing).
    public static func recommendedTier(for variant: ModelVariant) -> MemoryTier? {
        tier(for: variant, margin: spreadMarginBytes)
    }

    private static func tier(for variant: ModelVariant, margin: Int64) -> MemoryTier? {
        if variantLadder.contains(variant.id) { return recommendedTier(forVariantID: variant.id) }
        return MemoryTier.allCases.sorted().first { tier in
            guard let gigabytes = tier.minimumMemoryGB,
                  let side = maxSide(tier: tier, kind: .create, style: .standard),
                  let peak = variant.peak(kind: .create, side: side) else { return false }
            return peak + MemoryGuard.defaultHeadroomBytes + margin <= Int64(gigabytes) << 30
        }
    }

    /// The maximum side for a kind and style on a tier; nil for `.unsupported`.
    public static func maxSide(tier: MemoryTier, kind: WorkKind, style: Style) -> Int? {
        switch (tier, kind) {
        case (.unsupported, _): return nil
        case (_, .improve), (_, .upscale): return 0
        case (.small, _): return 768
        case (.medium, _): return 1024
        case (.large, .create): return style.carriesLettering ? 1024 : 1536
        case (.xlarge, .create): return style.carriesLettering ? 1024 : 2048
        case (.xlarge, .reference): return style.carriesLettering ? 1024 : 1536
        case (.large, _): return 1024
        case (.xlarge, .replace), (.xlarge, .instruct), (.xlarge, .extend): return 1536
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
    /// Variant IDs used only at `maxSide` while another candidate follows (Klein 9B on a tier that lists it): never a
    /// smaller 9B image where 4B would make a full-size one.
    public let fullSizeOnly: [String]

    public init(preferred: ModelVariant, fallbacks: [ModelVariant], kind: WorkKind, maxSide: Int,
                fullSizeOnly: [String] = []) {
        self.preferred = preferred
        self.fallbacks = fallbacks
        self.kind = kind
        self.maxSide = maxSide
        self.fullSizeOnly = fullSizeOnly
    }
}

public enum SelectionError: Error, Equatable {
    case unsupportedMac
    /// No model in the catalog does this task.
    case featureUnavailable(ImageTask)
    /// Models in the catalog do this task, but none of them is installed.
    case notInstalled(ImageTask)
}

public enum ModelSelector {
    /// (style, task, memory tier) → variant, fallbacks, work kind and maximum side. Variants missing from the
    /// catalog or not supporting the task are skipped; when none remains the feature is unavailable. `kind` is the
    /// task's own unless given (`JobRequest.workKind`: Remove by name runs as an instruct edit).
    ///
    /// `installed` (variant IDs) limits the choice to the models on this Mac: the larger models the tier lists (Klein
    /// 9B, best first), then the tier's own and smaller ones (largest → smallest), then larger installed ones (smallest
    /// first), which the memory guard may still turn down. Nil leaves out the larger models and counts every ladder
    /// variant: the model to recommend. The work size follows the tier either way.
    ///
    /// A task of another engine than FLUX (Upscale) has no ladder: `otherEngine` picks among the catalog's variants of
    /// that engine.
    public static func select(style: Style, task: ImageTask, kind: WorkKind? = nil, tier: MemoryTier,
                              catalog: ModelCatalog, installed: Set<String>? = nil) throws -> Selection {
        let kind = kind ?? task.workKind
        guard task.engine == .flux2 else {
            return try otherEngine(task: task, kind: kind, maxSide: WorkSizes.maxSide(tier: tier, kind: kind, style: style),
                                   catalog: catalog, installed: installed)
        }
        guard let preferredID = WorkSizes.preferredVariantID(tier: tier),
              let top = WorkSizes.variantLadder.firstIndex(of: preferredID),
              let maxSide = WorkSizes.maxSide(tier: tier, kind: kind, style: style) else {
            throw SelectionError.unsupportedMac
        }
        let doesTask = { (id: String) in catalog.variant(id: id).flatMap { $0.tasks.contains(task) ? $0 : nil } }
        let ladder = WorkSizes.variantLadder[...top].reversed().compactMap(doesTask)
        guard !ladder.isEmpty else { throw SelectionError.featureUnavailable(task) }
        guard let installed else {
            return Selection(preferred: ladder[0], fallbacks: Array(ladder.dropFirst()), kind: kind, maxSide: maxSide)
        }
        let listed = WorkSizes.largerModelIDs(tier: tier, catalog: catalog).compactMap(doesTask)
        let larger = (WorkSizes.variantLadder[(top + 1)...] + WorkSizes.unlistedLargerModelIDs(tier: tier, catalog: catalog))
            .compactMap(doesTask)
        let usable = (listed + ladder + larger).filter { installed.contains($0.id) }
        guard let preferred = usable.first else { throw SelectionError.notInstalled(task) }
        return Selection(preferred: preferred, fallbacks: Array(usable.dropFirst()), kind: kind, maxSide: maxSide,
                         fullSizeOnly: listed.map(\.id).filter(installed.contains))
    }

    /// The catalog's variants of the task's engine that do it, in catalog order (installed ones only when `installed`
    /// is given), on any supported tier: the first preferred, the rest fallbacks.
    private static func otherEngine(task: ImageTask, kind: WorkKind, maxSide: Int?, catalog: ModelCatalog,
                                    installed: Set<String>?) throws -> Selection {
        guard let maxSide else { throw SelectionError.unsupportedMac }
        let candidates = catalog.variants.filter { $0.engine == task.engine && $0.tasks.contains(task) }
        guard !candidates.isEmpty else { throw SelectionError.featureUnavailable(task) }
        let usable = installed.map { ids in candidates.filter { ids.contains($0.id) } } ?? candidates
        guard let preferred = usable.first else { throw SelectionError.notInstalled(task) }
        return Selection(preferred: preferred, fallbacks: Array(usable.dropFirst()), kind: kind, maxSide: maxSide)
    }
}
