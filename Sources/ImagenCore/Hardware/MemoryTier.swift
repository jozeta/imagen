/// How much unified memory this Mac has, bucketed into the tiers that decide model variant and work size.
/// Declaration order is the order of capability, so `Comparable` follows it.
public enum MemoryTier: String, Codable, CaseIterable, Comparable, Sendable {
    case unsupported, small, medium, large, xlarge

    private static let gib: UInt64 = 1 << 30

    /// The least memory, in GB as macOS counts it (binary), a Mac of this tier has; nil for `.unsupported`.
    public var minimumMemoryGB: Int? {
        switch self {
        case .unsupported: return nil
        case .small: return 16
        case .medium: return 24
        case .large: return 48
        case .xlarge: return 64
        }
    }

    /// The largest tier whose minimum this much memory reaches.
    public static func tier(forPhysicalMemory bytes: UInt64) -> MemoryTier {
        allCases.last { tier in tier.minimumMemoryGB.map { UInt64($0) * gib <= bytes } ?? false } ?? .unsupported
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
