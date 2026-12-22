/// A variant at a work-size side: what the guard lets the engine load.
public struct LoadPlan: Equatable, Sendable {
    public let variant: ModelVariant
    public let side: Int
}

public enum MemoryDecision: Equatable, Sendable {
    /// The plan the decision loads; nil for a refusal or an unmeasured size.
    public var plan: LoadPlan? {
        switch self {
        case let .load(plan), let .largestMeasured(plan), let .steppedDown(plan, _): return plan
        case .refuse, .unmeasured: return nil
        }
    }

    /// The preferred variant fits at the largest side.
    case load(LoadPlan)
    /// The preferred variant fits at its largest measured side, which is below the tier's: the model's own limit (no
    /// peak was measured for the larger sizes), not a shortage of memory.
    case largestMeasured(LoadPlan)
    /// Free memory was short, so a smaller size or variant was needed; `from` is the preferred variant at the largest
    /// side.
    case steppedDown(to: LoadPlan, from: LoadPlan) // swiftlint:disable:this identifier_name
    /// Nothing fits: the cheapest measured option's need (peak + headroom), which is more than what is free.
    case refuse(neededBytes: Int64, availableBytes: Int64)
    /// No candidate has a measured peak at any tried size, so the guard cannot judge (a catalog gap, not a
    /// shortage of memory).
    case unmeasured
}

/// Checks the catalog's measured peak memory against free memory before a model is loaded, so the Mac never
/// swaps to a crawl: steps the work size down first, then the variant, or refuses.
public enum MemoryGuard {
    private static let sides = [2048, 1536, 1024, 768, 512]

    /// Free memory kept beyond a plan's peak (the spike saw peaks vary ~1 GB with the input).
    public static let defaultHeadroomBytes = Int64(3) << 30

    /// A plan fits when its measured peak plus `headroomBytes` (the spike saw peaks vary ~1 GB with the input)
    /// is at most `availableBytes`. A size without a measured peak, or one the work can't use (`allows`, e.g. an
    /// Extend layout that would be too thin there), counts as not fitting.
    ///
    /// `selection.fullSizeOnly` variants (Klein 9B) are tried first at the full size only (for ✨ Improve: only when
    /// Generate Image at the tier's full size fits too, `fullSizeKind`/`fullSizeSide`); when none fits there, the
    /// other candidates are judged as usual, from their own full size. When no other candidate is left, they step down
    /// like any other.
    public static func decide(_ selection: Selection, availableBytes: Int64, headroomBytes: Int64 = defaultHeadroomBytes,
                              allows: (Int) -> Bool = { _ in true }) -> MemoryDecision {
        let candidates = [selection.preferred] + selection.fallbacks
        let others = candidates.filter { !selection.fullSizeOnly.contains($0.id) }
        if let next = others.first, others.count < candidates.count {
            if allows(selection.maxSide) {
                for variant in candidates where selection.fullSizeOnly.contains(variant.id) {
                    guard let peak = variant.peak(kind: selection.kind, side: selection.maxSide),
                          let fullPeak = variant.peak(kind: selection.fullSizeKind, side: selection.fullSizeSide),
                          max(peak, fullPeak) + headroomBytes <= availableBytes else { continue }
                    return .load(LoadPlan(variant: variant, side: selection.maxSide))
                }
            }
            let rest = Selection(preferred: next, fallbacks: Array(others.dropFirst()), kind: selection.kind,
                                 maxSide: selection.maxSide)
            return decide(rest, availableBytes: availableBytes, headroomBytes: headroomBytes, allows: allows)
        }
        let candidateSides = ([selection.maxSide] + sides.filter { $0 < selection.maxSide }).filter(allows)
        let first = LoadPlan(variant: selection.preferred, side: selection.maxSide)
        // The preferred variant's largest measured side: stepping down to it is not for memory.
        let largest = candidateSides.first { selection.preferred.peak(kind: selection.kind, side: $0) != nil }
            .map { LoadPlan(variant: selection.preferred, side: $0) }
        var cheapest: Int64?
        for variant in [selection.preferred] + selection.fallbacks {
            for side in candidateSides {
                guard let peak = variant.peak(kind: selection.kind, side: side) else { continue }
                let needed = peak + headroomBytes
                cheapest = min(cheapest ?? needed, needed)
                if needed <= availableBytes {
                    let plan = LoadPlan(variant: variant, side: side)
                    if plan == first { return .load(plan) }
                    return plan == largest ? .largestMeasured(plan) : .steppedDown(to: plan, from: first)
                }
            }
        }
        guard let cheapest else { return .unmeasured }
        return .refuse(neededBytes: cheapest, availableBytes: availableBytes)
    }
}
