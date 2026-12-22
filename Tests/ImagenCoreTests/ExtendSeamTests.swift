import CoreGraphics
import XCTest
@testable import ImagenCore

/// Extend's new strips are matched in tone to the photo along the seam, the correction fading out across the strip, so
/// no line shows where the photo ends.
final class ExtendSeamTests: XCTestCase {
    private func grey(_ width: Int, _ height: Int, _ value: Int, lower: Int? = nil) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            let level = UInt8(row >= height / 2 ? lower ?? value : value)
            for col in 0..<width {
                for channel in 0..<3 { bytes[(row * width + col) * 4 + channel] = level }
            }
        }
        return Compositor.image(from: bytes, width: width, height: height)!
    }

    private func finished(original: CGImage, generatedValue: Int, layout: ExtendLayout) throws -> (CGImage, ExtendGeometry) {
        let geometry = try ExtendGeometry.plan(source: CGSize(width: original.width, height: original.height),
                                               layout: layout, side: 1024).get()
        let generated = grey(Int(geometry.workCanvas.width), Int(geometry.workCanvas.height), generatedValue)
        return (try ExtendCanvas.finish(original: original, generated: generated, geometry: geometry), geometry)
    }

    private func level(_ image: CGImage, _ col: Int, _ row: Int) -> Int {
        Int(Compositor.rgbaBuffer(of: image, width: image.width, height: image.height)![(row * image.width + col) * 4])
    }

    func testTheStripMeetsThePhotosToneAndFadesBackOut() throws {
        let (result, geometry) = try finished(original: grey(512, 512, 118), generatedValue: 100, layout: .wider)
        let rect = geometry.originalRect, row = 256
        XCTAssertEqual(level(result, Int(rect.minX) - 1, row), 118, accuracy: 2, "at the seam: the photo's tone")
        XCTAssertEqual(level(result, Int(rect.minX) / 2, row), 109, accuracy: 3, "half way out")
        XCTAssertEqual(level(result, 0, row), 100, accuracy: 2, "the far edge: the model's own")
        XCTAssertEqual(level(result, Int(rect.maxX), row), 118, accuracy: 2, "the right seam too")
    }

    func testALargeToneStepIsStillMatched() throws {
        // The model's sky came out 30 levels lighter than the photo's (2026-12-22 check).
        let (result, geometry) = try finished(original: grey(512, 512, 120), generatedValue: 150, layout: .wider)
        XCTAssertEqual(level(result, Int(geometry.originalRect.minX) - 1, 256), 120, accuracy: 2)
    }

    func testAStepTooLargeToBeToneIsLeftAlone() throws {
        let (result, geometry) = try finished(original: grey(512, 512, 40), generatedValue: 200, layout: .wider)
        XCTAssertEqual(level(result, Int(geometry.originalRect.minX) - 1, 256), 200, accuracy: 1)
    }

    func testTheToneFollowsThePhotoAlongTheSeam() throws {
        let (result, geometry) = try finished(original: grey(512, 512, 118, lower: 130), generatedValue: 110,
                                              layout: .wider)
        let seam = Int(geometry.originalRect.minX) - 1
        XCTAssertEqual(level(result, seam, 60), 118, accuracy: 2)
        XCTAssertEqual(level(result, seam, 450), 130, accuracy: 2)
    }

    func testZoomOutMatchesEverySide() throws {
        let (result, geometry) = try finished(original: grey(400, 300, 118), generatedValue: 100, layout: .zoomOut)
        let rect = geometry.originalRect
        XCTAssertEqual(level(result, Int(rect.midX), Int(rect.minY) - 1), 118, accuracy: 2)
        XCTAssertEqual(level(result, Int(rect.midX), Int(rect.maxY)), 118, accuracy: 2)
        XCTAssertEqual(level(result, Int(rect.minX) - 1, Int(rect.midY)), 118, accuracy: 2)
    }
}
