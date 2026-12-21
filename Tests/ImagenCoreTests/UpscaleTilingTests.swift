import CoreGraphics
import XCTest
@testable import ImagenCore

/// Upscale's geometry: tile origins and which factors an image allows under the 64 MP output cap.
final class UpscaleTilingTests: XCTestCase {
    func testOriginsCoverTheSideInStepsOf224WithTheLastAlignedToTheEdge() {
        XCTAssertEqual(UpscaleTiling.axisOrigins(length: 256), [0])
        XCTAssertEqual(UpscaleTiling.axisOrigins(length: 100), [0], "under a tile: one, padded")
        XCTAssertEqual(UpscaleTiling.axisOrigins(length: 257), [0, 1])
        XCTAssertEqual(UpscaleTiling.axisOrigins(length: 480), [0, 224])
        XCTAssertEqual(UpscaleTiling.axisOrigins(length: 481), [0, 224, 225])
        XCTAssertEqual(UpscaleTiling.axisOrigins(length: 1000), [0, 224, 448, 672, 744])
        XCTAssertEqual(UpscaleTiling.axisOrigins(length: 2000).count, 9)
        for length in [257, 480, 481, 1000, 2000, 4000] {
            let origins = UpscaleTiling.axisOrigins(length: length)
            XCTAssertEqual(origins.last.map { $0 + 256 }, length, "\(length): the last ends at the edge")
            for (earlier, later) in zip(origins, origins.dropFirst()) {
                XCTAssertGreaterThanOrEqual(earlier + 256 - later, 32, "\(length): neighbours share at least the band")
                XCTAssertLessThanOrEqual(later - earlier, 224)
            }
        }
    }

    func testTilesAreEveryPairOfOrigins() {
        let tiling = UpscaleTiling(width: 481, height: 100)
        XCTAssertEqual(tiling.origins.map(\.x), [0, 224, 225])
        XCTAssertEqual(tiling.origins.map(\.y), [0, 0, 0])
        XCTAssertEqual(UpscaleTiling(width: 300, height: 300).origins.count, 4)
    }

    func testWeightsRampAcrossTheBandOnlyAfterTheFirstTile() {
        // Output pixels at scale 1: the later tile rises from 0 at its own edge to 1 across 32 px.
        XCTAssertEqual(UpscaleTiling.ramp(0, origin: 0, band: 32), 1)
        XCTAssertEqual(UpscaleTiling.ramp(0, origin: 224, band: 32), 0.5 / 32, accuracy: 1e-6)
        XCTAssertEqual(UpscaleTiling.ramp(31, origin: 224, band: 32), 31.5 / 32, accuracy: 1e-6)
        XCTAssertEqual(UpscaleTiling.ramp(32, origin: 224, band: 32), 1)
        XCTAssertEqual(UpscaleTiling.ramp(200, origin: 224, band: 32), 1)
    }

    func testFactorsUnderTheOutputCap() {
        XCTAssertEqual(OutputLimits.maxPixels, 64_000_000)
        XCTAssertEqual(ExtendGeometry.maxOutputPixels, OutputLimits.maxPixels, "one cap, shared with Extend")
        func allowed(_ width: Int, _ height: Int) -> [UpscaleFactor: UpscaleUnavailable?] {
            UpscaleFactor.allowed(for: CGSize(width: width, height: height))
        }
        XCTAssertEqual(allowed(2000, 2000), [.x2: nil, .x4: nil], "×4 is exactly 64,000,000: allowed")
        XCTAssertEqual(allowed(4000, 4000), [.x2: nil, .x4: .tooLarge])
        XCTAssertEqual(allowed(4001, 4000), [.x2: .tooLarge, .x4: .tooLarge])
        XCTAssertEqual(allowed(2001, 2000), [.x2: nil, .x4: .tooLarge], "one pixel more than the cap")
        XCTAssertEqual(allowed(64, 64), [.x2: nil, .x4: nil])
        XCTAssertEqual(UpscaleFactor.x2.unavailable(width: 4000, height: 4000), nil)
        XCTAssertEqual(UpscaleFactor.x4.unavailable(width: 2001, height: 2000), .tooLarge)
    }

    func testFactorNamesAndRawValues() {
        XCTAssertEqual(UpscaleFactor.allCases, [.x2, .x4])
        XCTAssertEqual(UpscaleFactor.allCases.map(\.rawValue), [2, 4])
        XCTAssertEqual(UpscaleFactor.allCases.map(\.displayName), ["×2", "×4"])
    }
}
