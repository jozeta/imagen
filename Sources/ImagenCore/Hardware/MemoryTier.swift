/// How much unified memory this Mac has, bucketed into the tiers that decide model variant and work size.
/// Declaration order is the order of capability, so `Comparable` follows it.
public enum MemoryTier: String, Codable, CaseIterable, Comparable, Sendable {
    case unsupported, small, medium, large, xlarge

    private static let gib: UInt64 = 1 << 30

    public static func tier(forPhysicalMemory bytes: UInt64) -> MemoryTier {
        switch bytes {
        case ..<(16 * gib): return .unsupported
        case ..<(24 * gib): return .small
        case ..<(48 * gib): return .medium
        case ..<(64 * gib): return .large
        default: return .xlarge
        }
    }

    /// The tier to work at: the chosen one (Settings; nil is Automatic), lower or higher than the detected one, except
    /// that a Mac below the minimum stays unsupported. The memory guard still checks every job.
    public static func effective(physical: MemoryTier, chosen: MemoryTier?) -> MemoryTier {
        guard physical != .unsupported, let chosen else { return physical }
        return chosen
    }

    public static func < (lhs: MemoryTier, rhs: MemoryTier) -> Bool {
        lhs.rank < rhs.rank
    }

    private var rank: Int {
        switch self {
        case .unsupported: return 0
        case .small: return 1
        case .medium: return 2
        case .large: return 3
        case .xlarge: return 4
        }
    }
}
