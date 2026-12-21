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

    func testForcedTierCanOnlyGoDown() {
        XCTAssertEqual(MemoryTier.effective(physical: .xlarge, forced: .small), .small)
        XCTAssertEqual(MemoryTier.effective(physical: .small, forced: .large), .small)
        XCTAssertEqual(MemoryTier.effective(physical: .medium, forced: nil), .medium)
    }

    func testSystemProbeReportsThisMac() {
        let probe = SystemMemoryProbe()
        XCTAssertGreaterThan(probe.physicalMemory, 0)
        XCTAssertGreaterThan(probe.availableMemory(), 0)
        XCTAssertLessThanOrEqual(probe.availableMemory(), probe.physicalMemory)
    }
}
