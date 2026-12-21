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

    /// A forced tier (a setting for testing or caution) can only lower the detected tier, never raise it.
    public static func effective(physical: MemoryTier, forced: MemoryTier?) -> MemoryTier {
        guard let forced else { return physical }
        return min(physical, forced)
    }

    public static func < (lhs: MemoryTier, rhs: MemoryTier) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}
