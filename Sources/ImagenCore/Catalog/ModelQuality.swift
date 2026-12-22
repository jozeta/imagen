import Foundation

/// How good a model's results are next to the other models that do the same job (Settings → Models shows it). The app
/// uses the best installed model that fits this Mac. Raw values are stored in the catalog: never rename one.
public enum ModelQuality: String, Codable, CaseIterable, Comparable, Sendable {
    case good, better, best

    public var displayName: String {
        switch self {
        case .good: return "Good"
        case .better: return "Better"
        case .best: return "Best"
        }
    }

    /// One to three: Good ★, Better ★★, Best ★★★.
    public var stars: Int { rank + 1 }

    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    public static func < (lhs: ModelQuality, rhs: ModelQuality) -> Bool { lhs.rank < rhs.rank }
}
