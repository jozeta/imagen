import Accelerate
import CoreGraphics
import XCTest
@testable import ImagenCore

/// Upscale's tiling and blending with fake tile models: equal tiles give identical pixels, band edges show no step,
/// padding is cropped, ×2 has its exact size, alpha keeps its shape, and cancelling stops between tiles.
final class TileUpscalerTests: XCTestCase {
    /// Nearest-neighbour ×4 of each tile, optionally plus a constant per call (to see seams), counting calls.
    final class FakeModel: TileModel, @unchecked Sendable {
        let tileSide = 256
        let scale = 4
        var offsets: [Float] = []
        private(set) var calls = 0

        func upscale(_ planar: [Float]) throws -> [Float] {
            let offset = calls < offsets.count ? offsets[calls] : 0
            calls += 1
            let side = tileSide, out = side * scale
            var result = [Float](repeating: 0, count: 3 * out * out)
            planar.withUnsafeBufferPointer { input in
                result.withUnsafeMutableBufferPointer { output in
                    for channel in 0..<3 {
                        for row in 0..<side {
                            let from = channel * side * side + row * side
                            let first = channel * out * out + row * scale * out
                            for col in 0..<out { output[first + col] = input[from + col / scale] + offset }
                            // The other rows of this source row are copies of the first.
                            for copy in 1..<scale {
                                (output.baseAddress! + first + copy * out).update(from: output.baseAddress! + first,
                                                                                   count: out)
                            }
                        }
                    }
                }
            }
            return result
        }
    }

    /// A deterministic pattern: every pixel different enough that a misplaced tile shows.
    func pattern(_ width: Int, _ height: Int, alpha: (Int, Int) -> UInt8 = { _, _ in 255 }) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            for col in 0..<width {
                let index = (row * width + col) * 4
                let opacity = alpha(col, row)
                let colour: [UInt8] = [UInt8((col * 7 + row * 3) % 256), UInt8((col * 13) % 256), UInt8((row * 11) % 256)]
                for channel in 0..<3 { bytes[index + channel] = UInt8(Int(colour[channel]) * Int(opacity) / 255) }
                bytes[index + 3] = opacity
            }
        }
        return Compositor.image(from: bytes, width: width, height: height)!
    }

    func rgba(_ image: CGImage) -> [UInt8] {
        Compositor.rgbaBuffer(of: image, width: image.width, height: image.height)!
    }

    func run(_ image: CGImage, _ factor: UpscaleFactor, model: FakeModel = FakeModel(),
             isCancelled: @escaping () -> Bool = { false }, progress: @escaping (Double) -> Void = { _ in }) throws -> CGImage {
        try TileUpscaler.run(image, factor: factor, model: model, isCancelled: isCancelled, progress: progress)
    }

    func testEqualTilesGiveANearestNeighbourX4Exactly() throws {
        for (width, height) in [(64, 64), (300, 257), (1000, 600)] {
            let image = pattern(width, height)
            let result = try run(image, .x4)
            XCTAssertEqual(result.width, width * 4)
            XCTAssertEqual(result.height, height * 4)
            let source = rgba(image), output = rgba(result)
            var mismatches = 0
            source.withUnsafeBufferPointer { source in
                output.withUnsafeBufferPointer { output in
                    var expected = [UInt8](repeating: 0, count: width * 16)
                    for row in 0..<height {
                        for col in 0..<(width * 4) {
                            (0..<4).forEach { expected[col * 4 + $0] = source[(row * width + col / 4) * 4 + $0] }
                        }
                        for copy in 0..<4 where memcmp(output.baseAddress! + (row * 4 + copy) * width * 16, expected,
                                                       width * 16) != 0 {
                            mismatches += 1
                        }
                    }
                }
            }
            XCTAssertEqual(mismatches, 0, "\(width) × \(height)")
        }
    }

    func testNoStepAcrossABand() throws {
        try assertNoStep(.x4)
    }

    /// ×2 halves each ×4 tile before blending: its band (64 output pixels) must hide the seams just as well.
    func testNoStepAcrossABandAtX2() throws {
        try assertNoStep(.x2)
    }

    private func assertNoStep(_ factor: UpscaleFactor, line: UInt = #line) throws {
        let width = 700, height = 300
        var bytes = [UInt8](repeating: 128, count: width * height * 4)
        for index in stride(from: 3, to: bytes.count, by: 4) { bytes[index] = 255 }
        let flat = Compositor.image(from: bytes, width: width, height: height)!
        let model = FakeModel()
        model.offsets = [0, 0.2, -0.1, 0.15, 0.05, -0.2, 0.1, 0]
        let output = rgba(try run(flat, factor, model: model))
        let outWidth = width * factor.rawValue, band = UpscaleTiling.defaultBand * factor.rawValue
        // The largest jump between neighbours: the ramp spreads 0.4 (≈ 102 levels) over the band.
        let slope = 0.4 * 255 / Double(band)
        var largest = 0
        for row in 0..<(height * factor.rawValue) {
            for col in 1..<outWidth {
                let here = Int(output[(row * outWidth + col) * 4]), left = Int(output[(row * outWidth + col - 1) * 4])
                largest = max(largest, abs(here - left))
                if row > 0 {
                    let above = Int(output[((row - 1) * outWidth + col) * 4])
                    largest = max(largest, abs(here - above))
                }
            }
        }
        XCTAssertLessThanOrEqual(Double(largest), slope + 1, "\(factor)", line: line)
    }

    func testX2IsExactlyTwiceTheSizeAndCloseToHalfTheX4() throws {
        let image = pattern(300, 257)
        let twice = try run(image, .x2)
        XCTAssertEqual(twice.width, 600)
        XCTAssertEqual(twice.height, 514)
        let fourTimes = try run(image, .x4)
        let halved = try XCTUnwrap(Resample.rgba(rgba(fourTimes), width: 1200, height: 1028, toWidth: 600, toHeight: 514))
        let output = rgba(twice)
        var total = 0
        for index in 0..<output.count where index % 4 != 3 { total += abs(Int(output[index]) - Int(halved[index])) }
        XCTAssertLessThan(Double(total) / Double(600 * 514 * 3), 2)
    }

    func testTransparentAreasKeepTheirAlphaAndColourHasNoDarkFringe() throws {
        let width = 300, height = 200
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            for col in 0..<(width / 2) {
                bytes[(row * width + col) * 4] = 230
                bytes[(row * width + col) * 4 + 1] = 40
                bytes[(row * width + col) * 4 + 3] = 255
            }
        }
        let image = Compositor.image(from: bytes, width: width, height: height)!
        for factor in UpscaleFactor.allCases {
            let result = try run(image, factor)
            let output = rgba(result), outWidth = width * factor.rawValue
            // Lanczos reaches a few source pixels: alpha may ring that far from the edge, no further.
            let reach = 6 * factor.rawValue
            for row in stride(from: 0, to: height * factor.rawValue, by: 7) {
                for col in 0..<outWidth {
                    let index = (row * outWidth + col) * 4
                    let alpha = Int(output[index + 3])
                    if col >= outWidth / 2 + reach { XCTAssertEqual(alpha, 0, "\(factor) \(col),\(row)") }
                    if col < outWidth / 2 - reach { XCTAssertEqual(alpha, 255, "\(factor) \(col),\(row)") }
                    guard alpha > 16 else { continue }
                    // Unpremultiplied colour stays the opaque half's: no black mixed in at the edge.
                    let red = Int(output[index]) * 255 / alpha, green = Int(output[index + 1]) * 255 / alpha
                    XCTAssertGreaterThan(red, 200, "\(factor) \(col),\(row)")
                    XCTAssertLessThan(abs(green - 40), 25, "\(factor) \(col),\(row)")
                }
            }
        }
    }

    func testAThinStripIsPaddedAndCropped() throws {
        let image = pattern(64, 600)
        let result = try run(image, .x4)
        XCTAssertEqual(result.width, 256)
        XCTAssertEqual(result.height, 2400)
        let source = rgba(image), output = rgba(result)
        XCTAssertEqual(Array(output[((2399 * 256) + 255) * 4..<((2399 * 256) + 256) * 4]),
                       Array(source[((599 * 64) + 63) * 4..<((599 * 64) + 64) * 4]))
    }

    func testCancellingAfterTheSecondTileStops() {
        let model = FakeModel()
        XCTAssertThrowsError(try run(pattern(700, 300), .x4, model: model, isCancelled: { model.calls >= 2 })) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(model.calls, 2)
    }

    func testProgressRisesToOne() throws {
        var values: [Double] = []
        _ = try run(pattern(500, 300), .x2, progress: { values.append($0) })
        XCTAssertEqual(values.last, 1)
        XCTAssertEqual(values, values.sorted())
        XCTAssertEqual(values.count, 6 + 1, "one per tile (3 × 2), then the finished image")
    }

    func testAModelGivingTheWrongCountFails() {
        final class Tiny: TileModel {
            let tileSide = 32, scale = 4
            func upscale(_ planar: [Float]) throws -> [Float] { [Float](repeating: 0, count: 3 * 128 * 128) }
        }
        XCTAssertThrowsError(try TileUpscaler.run(pattern(64, 64), factor: .x4, model: Tiny(), isCancelled: { false },
                                                  progress: { _ in }), "a tile no wider than the band") {
            XCTAssertEqual($0 as? UpscaleError, .badModelOutput)
        }
        final class Short: TileModel {
            let tileSide = 256, scale = 4
            func upscale(_ planar: [Float]) throws -> [Float] { [0, 1] }
        }
        XCTAssertThrowsError(try TileUpscaler.run(pattern(64, 64), factor: .x4, model: Short(), isCancelled: { false },
                                                  progress: { _ in })) {
            XCTAssertEqual($0 as? UpscaleError, .badModelOutput)
        }
    }
}
