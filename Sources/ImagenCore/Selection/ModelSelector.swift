/// The work-size table of the Global Constraints, in one place: which variant a tier prefers and the largest side
/// (of the ~square pixel budget) it may work at. Styles that carry lettering (`Style.carriesLettering`: Text, Logo / icon,
/// Sticker, Poster) create at 1024 at most, because larger sizes garble lettering. Create with reference images works at
/// 768 / 1024 / 1024 / 1536 (small → extra large; post-M1 spike), and so does Extend, for every style (its work canvas's
/// long side; Extend spike). ✨ Improve makes no image, Upscale has no work size (fixed tiles) and Select always encodes
/// 1024²: side 0 on every tier.
///
/// Every other FLUX variant in the catalog (FLUX.2 Klein 9B) is a larger model outside the ladder: it needs a Hugging
/// Face account, so no tier recommends it as the download, but a tier that lists it (`largerModelIDs`) prefers it over
/// 4B once it is installed. A tier lists it from the memory it is meant for (`recommendedTier(for:)`): every kind of
/// work fits at that tier's full size with the guard's headroom and `spreadMarginBytes` to spare.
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
        largerModels(in: catalog).filter { recommendedTier(for: $0).map { $0 <= tier } ?? false }.reversed().map(\.id)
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

    /// The memory a variant is meant for (Settings → Models, the "needs more memory" warning) and the smallest tier that
    /// lists it: a ladder variant's tier, or for a larger model the smallest tier on which every kind of work it has
    /// peaks for fits at that tier's full size (its largest measured size up to it) with the memory guard's headroom and
    /// `spreadMarginBytes` to spare. So where it is listed, it isn't preferred for one kind and passed over for the
    /// next. Nil when no tier does (or it has no peaks).
    public static func recommendedTier(for variant: ModelVariant) -> MemoryTier? {
        if variantLadder.contains(variant.id) { return recommendedTier(forVariantID: variant.id) }
        let kinds = Set(variant.peaks.map(\.kind))
        guard !kinds.isEmpty else { return nil }
        return MemoryTier.allCases.sorted().first { tier in
            guard let gigabytes = tier.minimumMemoryGB else { return false }
            let budget = (Int64(gigabytes) << 30) - MemoryGuard.defaultHeadroomBytes - spreadMarginBytes
            return kinds.allSatisfy { kind in
                guard let side = maxSide(tier: tier, kind: kind, style: variant.isAdult ? .adultPhoto : .standard),
                      let peak = variant.peaks.filter({ $0.kind == kind && $0.side <= side }).max(by: { $0.side < $1.side })
                else { return false }
                return peak.bytes <= budget
            }
        }
    }

    /// The maximum side for a kind and style on a tier; nil for `.unsupported`.
    public static func maxSide(tier: MemoryTier, kind: WorkKind, style: Style) -> Int? {
        if style.isAdult, kind == .create || kind == .replace { return adultSide(tier: tier) }
        switch (tier, kind) {
        case (.unsupported, _): return nil
        case (_, .improve), (_, .upscale), (_, .select), (_, .erase): return 0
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

extension WorkSizes {
    /// Adult styles (Z-Image) work at 768 / 1024 / 1024 / 1536, small → extra large (design 2026-12-22-adult-mode).
    static func adultSide(tier: MemoryTier) -> Int? {
        switch tier {
        case .unsupported: return nil
        case .small: return 768
        case .medium, .large: return 1024
        case .xlarge: return 1536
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
    /// The work a `fullSizeOnly` variant must also fit, at its full size, to be used: the selection's own, except for
    /// ✨ Improve, which follows Generate Image at the tier's full size (the encoder that rewrites the prompt is then the
    /// one that makes the image).
    public let fullSizeKind: WorkKind
    public let fullSizeSide: Int

    public init(preferred: ModelVariant, fallbacks: [ModelVariant], kind: WorkKind, maxSide: Int,
                fullSizeOnly: [String] = [], fullSize: (kind: WorkKind, side: Int)? = nil) {
        self.preferred = preferred
        self.fallbacks = fallbacks
        self.kind = kind
        self.maxSide = maxSide
        self.fullSizeOnly = fullSizeOnly
        fullSizeKind = fullSize?.kind ?? kind
        fullSizeSide = fullSize?.side ?? maxSide
    }
}

public enum SelectionError: Error, Equatable {
    case unsupportedMac
    /// No model in the catalog does this task.
    case featureUnavailable(ImageTask)
    /// Models in the catalog do this task, but none of them is installed.
    case notInstalled(ImageTask)
    /// The model for the work is meant for a larger Mac (this tier or above): Z-Image for Adult styles.
    case needsMoreMemory(MemoryTier)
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
    ///
    /// For ✨ Improve (`kind: .improve`), `improving` is the work Generate Image will run with the rewritten text:
    /// `.create`, or `.reference` when reference images come with it. A full-size-only model is used for Improve only
    /// when that work fits at the tier's full size too, so the encoder that rewrites is the one that makes the image.
    public static func select(style: Style, task: ImageTask, kind: WorkKind? = nil, improving: WorkKind = .create,
                              tier: MemoryTier, catalog: ModelCatalog, installed: Set<String>? = nil) throws -> Selection {
        let kind = kind ?? task.workKind
        guard task.engine == .flux2, kind != .erase else {
            return try otherEngine(task: task, kind: kind, tier: tier, catalog: catalog, installed: installed)
        }
        // Upscale and Select (above) ignore the style; every FLUX task with an Adult style goes to Z-Image or nowhere.
        if style.isAdult {
            // Create from text, or Replace on the crop (image to image), each on its own peaks.
            guard (task == .create && kind == .create) || (task == .replace && kind == .replace) else {
                throw SelectionError.featureUnavailable(task)
            }
            return try adult(style: style, kind: kind, tier: tier, catalog: catalog, installed: installed)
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
        let imageSide = WorkSizes.maxSide(tier: tier, kind: improving, style: style)
        return Selection(preferred: preferred, fallbacks: Array(usable.dropFirst()), kind: kind, maxSide: maxSide,
                         fullSizeOnly: listed.map(\.id).filter(installed.contains),
                         fullSize: kind == .improve ? imageSide.map { (improving, $0) } : nil)
    }

    /// Adult styles: the catalog's adult variants (Z-Image), Generate Image from text only, on a tier they are meant for.
    private static func adult(style: Style, kind: WorkKind, tier: MemoryTier, catalog: ModelCatalog,
                              installed: Set<String>?) throws -> Selection {
        let task = ImageTask.create
        guard let maxSide = WorkSizes.adultSide(tier: tier) else { throw SelectionError.unsupportedMac }
        // A photo-only model (the realism fine-tune) makes Uncensored photos and nothing else.
        let candidates = catalog.variants.filter { $0.isAdult && (!$0.isPhotoOnly || style == .adultPhoto) }
        guard !candidates.isEmpty else { throw SelectionError.featureUnavailable(task) }
        let usable = byQuality(installed.map { ids in candidates.filter { ids.contains($0.id) } } ?? candidates, tier: tier)
        guard let preferred = usable.first else { throw SelectionError.notInstalled(task) }
        if let needed = WorkSizes.recommendedTier(for: preferred), needed > tier {
            throw SelectionError.needsMoreMemory(needed)
        }
        // Every model meant for this tier but the one meant for the least memory (4-bit Turbo) is used at the full
        // size only: short of memory, that one steps down rather than a better one shrinking the image. Models meant
        // for more memory come last and may step down too (as larger FLUX models do).
        let needs = { (variant: ModelVariant) in WorkSizes.recommendedTier(for: variant) ?? .xlarge }
        let anchor = usable.min { needs($0) < needs($1) }
        return Selection(preferred: preferred, fallbacks: Array(usable.dropFirst()), kind: kind, maxSide: maxSide,
                         fullSizeOnly: usable.filter { $0.id != anchor?.id && needs($0) <= tier }.map(\.id))
    }

    /// The catalog's variants of the task's engine that do it (installed ones only when `installed` is given), on any
    /// supported tier: the first in `byQuality` order, with no fallbacks.
    private static func otherEngine(task: ImageTask, kind: WorkKind, tier: MemoryTier, catalog: ModelCatalog,
                                    installed: Set<String>?) throws -> Selection {
        guard let maxSide = WorkSizes.maxSide(tier: tier, kind: kind, style: .standard) else { throw SelectionError.unsupportedMac }
        // Remove's erase work runs on an inpainter (LaMa), not on its task's engine (FLUX).
        let engine = kind == .erase ? ModelEngine.coreMLInpainter : task.engine
        let candidates = catalog.variants.filter { $0.engine == engine && $0.tasks.contains(task) }
        guard !candidates.isEmpty else { throw SelectionError.featureUnavailable(task) }
        let usable = byQuality(installed.map { ids in candidates.filter { ids.contains($0.id) } } ?? candidates, tier: tier)
        guard let preferred = usable.first else { throw SelectionError.notInstalled(task) }
        // No fallbacks: these models are small (under 1 GB), and switching between them would reload the model and,
        // for Select, re-encode the image on every click that landed on another one.
        return Selection(preferred: preferred, fallbacks: [], kind: kind, maxSide: maxSide)
    }

    /// Models of one kind in the order to try them: those meant for this tier or less, best first (a photo-only one
    /// first among equals); then those meant for more memory, the smallest first. Other ties keep the catalog's order.
    static func byQuality(_ variants: [ModelVariant], tier: MemoryTier) -> [ModelVariant] {
        let needs = { (variant: ModelVariant) in WorkSizes.recommendedTier(for: variant) ?? .small }
        let fits = variants.filter { needs($0) <= tier }
        let larger = variants.filter { needs($0) > tier }
        // Equal rank: a specialist (photo-only, only offered for its style) first.
        return stableSorted(fits) { left, right in
            let ranks = (left.quality ?? .good, right.quality ?? .good)
            return ranks.0 != ranks.1 ? ranks.0 > ranks.1 : left.isPhotoOnly && !right.isPhotoOnly
        }
            + stableSorted(larger) { needs($0) < needs($1) }
    }

    private static func stableSorted(_ variants: [ModelVariant],
                                     by before: (ModelVariant, ModelVariant) -> Bool) -> [ModelVariant] {
        variants.enumerated().sorted { left, right in
            before(left.element, right.element) || !before(right.element, left.element) && left.offset < right.offset
        }.map(\.element)
    }
}
