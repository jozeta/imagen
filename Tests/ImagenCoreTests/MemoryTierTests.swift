import XCTest
@testable import ImagenCore

final class MemoryTierTests: XCTestCase {
    func testTierThresholds() {
        let gib: UInt64 = 1 << 30
        XCTAssertEqual(MemoryTier.tier(forPhysicalMemory: 8 * gib), .unsupported)
        XCTAssertEqual(MemoryTier.tier(forPhysicalMemory: 16 * gib), .small)
        XCTAssertEqual(MemoryTier.tier(forPhysicalMemory: 18 * gib), .small)
        XCTAssertEqual(MemoryTier.tier(forPhysicalMemory: 24 * gib), .medium)
        XCTAssertEqual(MemoryTier.tier(forPhysicalMemory: 36 * gib), .medium)
        XCTAssertEqual(MemoryTier.tier(forPhysicalMemory: 48 * gib), .large)
        XCTAssertEqual(MemoryTier.tier(forPhysicalMemory: 63 * gib), .large)
        XCTAssertEqual(MemoryTier.tier(forPhysicalMemory: 64 * gib), .xlarge)
        XCTAssertEqual(MemoryTier.tier(forPhysicalMemory: 128 * gib), .xlarge)
    }

    func testTheChosenTierWinsUnlessTheMacIsUnsupported() {
        let supported: [MemoryTier] = [.small, .medium, .large, .xlarge]
        for physical in MemoryTier.allCases {
            XCTAssertEqual(MemoryTier.effective(physical: physical, chosen: nil), physical, "automatic on \(physical)")
            for chosen in supported {
                let expected = physical == .unsupported ? .unsupported : chosen
                XCTAssertEqual(MemoryTier.effective(physical: physical, chosen: chosen), expected, "\(physical) \(chosen)")
            }
        }
        // Higher than detected is allowed (the memory guard still protects each job).
        XCTAssertEqual(MemoryTier.effective(physical: .small, chosen: .xlarge), .xlarge)
        XCTAssertEqual(MemoryTier.effective(physical: .xlarge, chosen: .small), .small)
        XCTAssertEqual(MemoryTier.effective(physical: .unsupported, chosen: .large), .unsupported)
    }

    func testSystemProbeReportsThisMac() {
        let probe = SystemMemoryProbe()
        XCTAssertGreaterThan(probe.physicalMemory, 0)
        XCTAssertGreaterThan(probe.availableMemory(), 0)
        XCTAssertLessThanOrEqual(probe.availableMemory(), probe.physicalMemory)
    }

    func testTiersCompareInCapabilityOrder() {
        let ordered: [MemoryTier] = [.unsupported, .small, .medium, .large, .xlarge]
        XCTAssertEqual(ordered, MemoryTier.allCases)
        XCTAssertEqual(MemoryTier.allCases.sorted(by: >), ordered.reversed())
        XCTAssertLessThan(MemoryTier.small, .large)
        XCTAssertFalse(MemoryTier.xlarge < .xlarge)
    }

    func testSystemProbeCanBeReadRepeatedly() {
        let probe = SystemMemoryProbe()
        for _ in 0..<2000 { XCTAssertGreaterThan(probe.availableMemory(), 0) }
    }
}
