/// A variant at a work-size side: what the guard lets the engine load.
public struct LoadPlan: Equatable, Sendable {
    public let variant: ModelVariant
    public let side: Int
}

public enum MemoryDecision: Equatable, Sendable {
    /// The preferred variant fits at the largest side.
    case load(LoadPlan)
    /// A smaller size or variant was needed; `from` is the preferred variant at the largest side.
    case steppedDown(to: LoadPlan, from: LoadPlan) // swiftlint:disable:this identifier_name
    /// Nothing fits: the cheapest option's need (peak + headroom) against what is free.
    case refuse(neededBytes: Int64, availableBytes: Int64)
}

/// Checks the catalog's measured peak memory against free memory before a model is loaded, so the Mac never
/// swaps to a crawl: steps the work size down first, then the variant, or refuses.
public enum MemoryGuard {
    private static let sides = [2048, 1536, 1024, 768, 512]

    /// A plan fits when its measured peak plus `headroomBytes` (the spike saw peaks vary ~1 GB with the input)
    /// is at most `availableBytes`. A size without a measured peak counts as not fitting.
    public static func decide(_ selection: Selection, availableBytes: Int64,
                              headroomBytes: Int64 = Int64(3) << 30) -> MemoryDecision {
        let candidateSides = sides.filter { $0 <= selection.maxSide }
        let first = LoadPlan(variant: selection.preferred, side: selection.maxSide)
        var cheapest: Int64?
        for variant in [selection.preferred] + selection.fallbacks {
            for side in candidateSides {
                guard let peak = variant.peak(kind: selection.kind, side: side) else { continue }
                let needed = peak + headroomBytes
                cheapest = min(cheapest ?? needed, needed)
                if needed <= availableBytes {
                    let plan = LoadPlan(variant: variant, side: side)
                    return plan == first ? .load(plan) : .steppedDown(to: plan, from: first)
                }
            }
        }
        return .refuse(neededBytes: cheapest ?? headroomBytes, availableBytes: availableBytes)
    }
}
