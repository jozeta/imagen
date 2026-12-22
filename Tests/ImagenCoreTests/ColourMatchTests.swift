import XCTest
@testable import ImagenCore

/// The model's patch drifts in colour from the photo (a fill a few levels darker reads as a band). The drift is
/// measured around the brushed area and taken out of the whole patch, smoothly.
final class ColourMatchTests: XCTestCase {
    private let side = 64

    private func image(_ value: (Int, Int) -> UInt8) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for row in 0..<side {
            for col in 0..<side {
                for channel in 0..<3 { pixels[(row * side + col) * 4 + channel] = value(col, row) }
            }
        }
        return pixels
    }

    private var hole: [UInt8] {
        (0..<side * side).map { (20..<44).contains($0 / side) && (20..<44).contains($0 % side) ? 255 : 0 }
    }

    private func value(_ pixels: [UInt8], _ col: Int, _ row: Int) -> Int { Int(pixels[(row * side + col) * 4]) }

    func testAnEvenDriftIsTakenOut() {
        // The photo is 150 with a dark object in the hole; the model drew 140 everywhere, the object gone.
        let photo = image { col, row in (20..<44).contains(col) && (20..<44).contains(row) ? 20 : 150 }
        let patch = image { _, _ in 140 }
        let matched = ColourMatch.matched(patch: patch, photo: photo, unknown: hole, width: side, height: side)
        XCTAssertEqual(value(matched, 32, 32), 150, "the object's dark pixels never count")
        XCTAssertEqual(value(matched, 5, 5), 150)
    }

    func testDetailInThePatchIsKept() {
        let photo = image { _, _ in 150 }
        let patch = image { col, _ in col == 32 ? 60 : 140 }
        let matched = ColourMatch.matched(patch: patch, photo: photo, unknown: hole, width: side, height: side)
        XCTAssertEqual(value(matched, 32, 32) - value(matched, 30, 32), 60 - 140, "only the drift moves")
    }

    func testADriftThatChangesAcrossTheImageIsFollowed() {
        // The patch is darker on the left than on the right of the hole: the correction is too.
        let photo = image { _, _ in 150 }
        let patch = image { col, _ in UInt8(130 + col / 4) }
        let matched = ColourMatch.matched(patch: patch, photo: photo, unknown: hole, width: side, height: side)
        for col in [22, 32, 42] {
            XCTAssertEqual(value(matched, col, 32), 150, accuracy: 2, "column \(col)")
        }
    }

    func testAChangeTooLargeToBeDriftIsNotCounted() {
        // Left of the hole the model changed a dark shadow to sky (+90): content, not drift.
        let photo = image { col, _ in col < 16 ? 60 : 150 }
        let patch = image { _, _ in 145 }
        let matched = ColourMatch.matched(patch: patch, photo: photo, unknown: hole, width: side, height: side)
        XCTAssertEqual(value(matched, 32, 32), 150)
    }

    func testAlphaAndSizeAreKept() {
        let photo = image { _, _ in 150 }
        let patch = image { _, _ in 140 }
        let matched = ColourMatch.matched(patch: patch, photo: photo, unknown: hole, width: side, height: side)
        XCTAssertEqual(matched.count, patch.count)
        XCTAssertEqual(matched[3], 255)
    }

    func testNothingKnownLeavesThePatch() {
        let patch = image { _, _ in 140 }
        let all = [UInt8](repeating: 255, count: side * side)
        XCTAssertEqual(ColourMatch.matched(patch: patch, photo: image { _, _ in 0 }, unknown: all, width: side,
                                           height: side), patch)
    }
}
