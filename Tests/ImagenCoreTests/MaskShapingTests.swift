import XCTest
@testable import ImagenCore

/// Growing, shrinking and softening a one-byte-per-pixel mask: Remove covers a little past the brush, Replace keeps the
/// model inside it.
final class MaskShapingTests: XCTestCase {
    static func dot(_ side: Int = 21) -> [UInt8] {
        var mask = [UInt8](repeating: 0, count: side * side)
        mask[(side / 2) * side + side / 2] = 255
        return mask
    }

    static func square(_ side: Int, from low: Int, to high: Int) -> [UInt8] {
        (0..<side * side).map { (low..<high).contains($0 / side) && (low..<high).contains($0 % side) ? 255 : 0 }
    }

    func testDilationGrowsByTheRadius() {
        let grown = MaskShaping.dilated(Self.dot(), width: 21, height: 21, radius: 3)
        XCTAssertEqual(grown.filter { $0 == 255 }.count, 49)
        XCTAssertEqual(grown[10 * 21 + 13], 255)
        XCTAssertEqual(grown[10 * 21 + 14], 0)
    }

    func testErosionShrinksByTheRadius() {
        let shrunk = MaskShaping.eroded(Self.square(21, from: 5, to: 16), width: 21, height: 21, radius: 2)
        XCTAssertEqual(shrunk.filter { $0 == 255 }.count, 7 * 7)
        XCTAssertEqual(shrunk[6 * 21 + 10], 0)
        XCTAssertEqual(shrunk[7 * 21 + 10], 255)
    }

    func testInwardFeatherStaysInsideTheMask() {
        let mask = Self.square(41, from: 10, to: 31)
        let soft = MaskShaping.featheredInside(mask, width: 41, height: 41, radius: 4)
        for index in 0..<mask.count where mask[index] == 0 { XCTAssertEqual(soft[index], 0) }
        XCTAssertEqual(soft[20 * 41 + 20], 255, "the middle stays fully on")
        XCTAssertGreaterThan(soft[20 * 41 + 10], 0)
        XCTAssertLessThan(soft[20 * 41 + 10], 255, "the edge is soft")
    }

    /// A stroke narrower than the feather keeps full strength along its middle, so Replace never drops a thin stroke.
    func testAThinStrokeKeepsItsMiddle() {
        var mask = [UInt8](repeating: 0, count: 61 * 61)
        for row in 10..<50 { for col in 27..<34 { mask[row * 61 + col] = 255 } } // 7 px wide
        let soft = MaskShaping.featheredInside(mask, width: 61, height: 61, radius: 20)
        XCTAssertEqual(soft[30 * 61 + 30], 255, "the stroke's middle")
        XCTAssertLessThan(soft[30 * 61 + 27], 255, "its edge is soft")
        XCTAssertEqual(soft[30 * 61 + 25], 0)
    }

    func testBlurSoftensBothWays() {
        let mask = Self.square(41, from: 10, to: 31)
        let soft = MaskShaping.blurred(mask, width: 41, height: 41, radius: 4)
        XCTAssertGreaterThan(soft[20 * 41 + 8], 0, "reaches outside")
        XCTAssertLessThan(soft[20 * 41 + 10], 255, "and softens inside")
        XCTAssertEqual(soft[20 * 41 + 0], 0)
    }

    func testRadiusZeroChangesNothing() {
        let mask = Self.square(21, from: 5, to: 16)
        XCTAssertEqual(MaskShaping.dilated(mask, width: 21, height: 21, radius: 0), mask)
        XCTAssertEqual(MaskShaping.blurred(mask, width: 21, height: 21, radius: 0), mask)
    }
}
