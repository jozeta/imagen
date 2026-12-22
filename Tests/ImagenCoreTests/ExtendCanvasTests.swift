import CoreGraphics
import XCTest
@testable import ImagenCore

/// Extend's model inputs (noise canvas with the source, the mask) and the paste-back of the original.
final class ExtendCanvasTests: XCTestCase {
    // MARK: - Helpers

    /// A patterned image: every pixel differs from its neighbours, so a shifted or rescaled copy would not match.
    static func pattern(_ width: Int, _ height: Int, salt: Int = 0) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            for col in 0..<width {
                let index = (row * width + col) * 4
                bytes[index] = UInt8((col * 7 + row * 3 + salt) % 256)
                bytes[index + 1] = UInt8((col * 5 + row * 11 + salt * 3) % 256)
                bytes[index + 2] = UInt8((col * 13 + row * 2) % 256)
            }
        }
        return Compositor.image(from: bytes, width: width, height: height)!
    }

    static func rgba(_ image: CGImage) -> [UInt8] {
        Compositor.rgbaBuffer(of: image, width: image.width, height: image.height)!
    }

    static func grey(_ image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height)
        bytes.withUnsafeMutableBytes { buffer in
            let ctx = Mask.greyContext(width: image.width, height: image.height, data: buffer.baseAddress)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }

    private func geometry(_ width: CGFloat, _ height: CGFloat, _ layout: ExtendLayout, side: Int = 1024) throws -> ExtendGeometry {
        try ExtendGeometry.plan(source: CGSize(width: width, height: height), layout: layout, side: side).get()
    }

    // MARK: - Canvas

    func testTheCanvasHoldsTheScaledSourceInNoise() throws {
        let geometry = try geometry(1001, 777, .wider)
        let pass = geometry.passes[0]
        let source = Self.pattern(1001, 777)
        let canvas = try XCTUnwrap(ExtendCanvas.canvas(for: pass, source: source, seed: 7))
        XCTAssertEqual([canvas.width, canvas.height], [Int(pass.canvas.width), Int(pass.canvas.height)])

        let pixels = Self.rgba(canvas)
        let rect = pass.sourceRect
        let scaled = Compositor.rgbaBuffer(of: source, width: Int(rect.width), height: Int(rect.height))!
        let width = canvas.width
        for row in 0..<Int(rect.height) {
            let start = ((Int(rect.minY) + row) * width + Int(rect.minX)) * 4
            let expected = scaled[(row * Int(rect.width) * 4)..<((row + 1) * Int(rect.width) * 4)]
            XCTAssertEqual(Array(pixels[start..<(start + Int(rect.width) * 4)]), Array(expected), "row \(row)")
        }

        // The strips: grey noise around 128 with σ about 32, opaque.
        var values: [Double] = []
        for row in 0..<canvas.height {
            for col in 0..<Int(rect.minX) {
                let index = (row * width + col) * 4
                XCTAssertEqual(pixels[index], pixels[index + 1])
                XCTAssertEqual(pixels[index], pixels[index + 2])
                XCTAssertEqual(pixels[index + 3], 255)
                values.append(Double(pixels[index]))
            }
        }
        let mean = values.reduce(0, +) / Double(values.count)
        let deviation = (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)).squareRoot()
        XCTAssertEqual(mean, 128, accuracy: 2)
        XCTAssertEqual(deviation, 32, accuracy: 2)
    }

    func testTheSameSeedGivesTheSameCanvas() throws {
        let pass = try geometry(640, 480, .wider).passes[0]
        let source = Self.pattern(640, 480)
        let first = Self.rgba(try XCTUnwrap(ExtendCanvas.canvas(for: pass, source: source, seed: 42)))
        let again = Self.rgba(try XCTUnwrap(ExtendCanvas.canvas(for: pass, source: source, seed: 42)))
        let other = Self.rgba(try XCTUnwrap(ExtendCanvas.canvas(for: pass, source: source, seed: 43)))
        XCTAssertEqual(first, again)
        XCTAssertNotEqual(first, other)
    }

    // MARK: - Mask

    func testTheMaskIsWhiteInTheStripsBlackInTheKeepWithARampOnGrowingSides() throws {
        let pass = try geometry(1024, 1024, .wider).passes[0] // 1024 × 576, source at x 224, 576 wide
        let mask = try XCTUnwrap(ExtendCanvas.mask(for: pass, ramp: 32))
        XCTAssertEqual([mask.width, mask.height], [1024, 576])
        let values = Self.grey(mask)
        let rect = pass.sourceRect
        func value(_ col: Int, _ row: Int) -> UInt8 { values[row * mask.width + col] }
        for row in [0, 100, 575] {
            for col in [0, Int(rect.minX) - 1, Int(rect.maxX), 1023] { XCTAssertEqual(value(col, row), 255, "strip") }
            for col in [Int(rect.minX) + 32, Int(rect.midX), Int(rect.maxX) - 33] { XCTAssertEqual(value(col, row), 0, "keep") }
            // Left ramp falls from the strip to the keep, right ramp rises toward its strip.
            let left = (0..<32).map { value(Int(rect.minX) + $0, row) }
            let right = (0..<32).map { value(Int(rect.maxX) - 1 - $0, row) }
            for ramp in [left, right] {
                XCTAssertEqual(ramp, ramp.sorted(by: >), "monotonic")
                XCTAssertGreaterThan(ramp[0], 200)
                XCTAssertLessThan(ramp[31], 16)
                XCTAssertGreaterThan(ramp[31], 0)
            }
        }
        // No ramp on the sides that don't grow: the keep runs to the top and bottom edges.
        XCTAssertEqual(value(Int(rect.midX), 0), 0)
        XCTAssertEqual(value(Int(rect.midX), 575), 0)
    }

    func testTheRampIsAtMostHalfTheKeep() throws {
        let pass = ExtendPass(canvas: CGSize(width: 128, height: 64), sourceRect: CGRect(x: 40, y: 0, width: 40, height: 64),
                              growing: [.left, .right])
        let values = Self.grey(try XCTUnwrap(ExtendCanvas.mask(for: pass, ramp: 32)))
        let row = (40..<80).map { values[10 * 128 + $0] }
        XCTAssertEqual(Array(row[0..<20]), Array(row[0..<20]).sorted(by: >), "left half ramps down")
        XCTAssertEqual(row[19], row[20], "the two ramps meet in the middle")
        XCTAssertTrue(row.allSatisfy { $0 > 0 }, "no flat keep left in a 40 px keep with 20 px ramps")
    }

    // MARK: - Finish

    func testFinishPastesTheOriginalBackByteForByte() throws {
        let geometry = try geometry(1001, 777, .wider)
        let original = Self.pattern(1001, 777)
        let generated = Self.pattern(Int(geometry.workCanvas.width), Int(geometry.workCanvas.height), salt: 99)
        let result = try ExtendCanvas.finish(original: original, generated: generated, geometry: geometry)
        XCTAssertEqual([CGFloat(result.width), CGFloat(result.height)], [geometry.finalSize.width, geometry.finalSize.height])

        let out = Self.rgba(result), source = Self.rgba(original)
        let rect = geometry.originalRect
        let band = Int((32 / geometry.scale).rounded())
        let width = result.width
        // Inside the ramp, every pixel is the original's.
        for row in stride(from: 0, to: 777, by: 7) {
            for col in band..<(1001 - band) {
                let outIndex = (row * width + Int(rect.minX) + col) * 4, srcIndex = (row * 1001 + col) * 4
                XCTAssertEqual(Array(out[outIndex..<(outIndex + 4)]), Array(source[srcIndex..<(srcIndex + 4)]),
                               "\(col), \(row)")
                if out[outIndex] != source[srcIndex] { return }
            }
        }
        // The strips come from the model's canvas scaled to the final size, at most nudged in tone (`ExtendSeam`).
        let scaled = Compositor.rgbaBuffer(of: generated, width: width, height: result.height)!
        for row in stride(from: 0, to: result.height, by: 13) {
            for col in Array(0..<Int(rect.minX)) + Array(Int(rect.maxX)..<width) {
                let index = (row * width + col) * 4
                let nudge = (0..<3).map { abs(Int(out[index + $0]) - Int(scaled[index + $0])) }.max() ?? 0
                XCTAssertLessThanOrEqual(nudge, Int(ExtendSeam.maxTone), "\(col), \(row)")
                XCTAssertEqual(out[index + 3], scaled[index + 3])
                if nudge > Int(ExtendSeam.maxTone) { return }
            }
        }
    }

    func testTheRampBlendsFromTheModelsCanvasToTheOriginal() throws {
        let geometry = try geometry(512, 512, .wider)
        let original = JobRunnerTests.solid(512, 512, red: 1, green: 0, blue: 0)
        let generated = JobRunnerTests.solid(Int(geometry.workCanvas.width), Int(geometry.workCanvas.height),
                                             red: 0, green: 0, blue: 1)
        let result = try ExtendCanvas.finish(original: original, generated: generated, geometry: geometry)
        let out = Self.rgba(result)
        let rect = geometry.originalRect
        let row = 200
        let reds = (Int(rect.minX)..<Int(rect.minX) + 80).map { out[(row * result.width + $0) * 4] }
        XCTAssertEqual(reds, reds.sorted(), "the original fades in across the ramp")
        XCTAssertLessThan(reds[0], 20)
        XCTAssertEqual(reds.last, 255)
        XCTAssertTrue(reds.contains { $0 > 60 && $0 < 200 }, "a blend, not a hard edge")
        // The top and bottom don't grow: the original reaches them unblended.
        XCTAssertEqual(out[(0 * result.width + Int(rect.midX)) * 4], 255)
        XCTAssertEqual(out[((result.height - 1) * result.width + Int(rect.midX)) * 4], 255)
    }

    func testZoomOutBlendsOnEverySide() throws {
        let geometry = try geometry(400, 300, .zoomOut)
        let original = JobRunnerTests.solid(400, 300, red: 1, green: 0, blue: 0)
        let generated = JobRunnerTests.solid(Int(geometry.workCanvas.width), Int(geometry.workCanvas.height),
                                             red: 0, green: 0, blue: 1)
        let out = Self.rgba(try ExtendCanvas.finish(original: original, generated: generated, geometry: geometry))
        let rect = geometry.originalRect, width = Int(geometry.finalSize.width)
        func red(_ col: Int, _ row: Int) -> UInt8 { out[(row * width + col) * 4] }
        XCTAssertLessThan(red(Int(rect.minX), Int(rect.midY)), 20)
        XCTAssertLessThan(red(Int(rect.maxX) - 1, Int(rect.midY)), 20)
        XCTAssertLessThan(red(Int(rect.midX), Int(rect.minY)), 20)
        XCTAssertLessThan(red(Int(rect.midX), Int(rect.maxY) - 1), 20)
        XCTAssertEqual(red(Int(rect.midX), Int(rect.midY)), 255)
    }

    func testACappedOutputScalesTheOriginalToo() throws {
        // The plan for 256² Wider, as the output cap would scale it, at a size a test can afford: the saved image is at
        // half the original's scale, and the original sits in it scaled the same way.
        let plan = try geometry(256, 256, .wider)
        XCTAssertEqual(plan.scale, 1)
        XCTAssertEqual(plan.outputScale, 1)
        let half = 0.5
        let rect = plan.originalRect
        let geometry = ExtendGeometry(finalSize: CGSize(width: (plan.finalSize.width * half).rounded(.down),
                                                        height: (plan.finalSize.height * half).rounded(.down)),
                                      originalRect: CGRect(x: rect.minX * half, y: rect.minY * half,
                                                           width: rect.width * half, height: rect.height * half),
                                      scale: plan.scale, outputScale: half, workCanvas: plan.workCanvas,
                                      workSourceRect: plan.workSourceRect, passes: plan.passes, ramp: plan.ramp)
        let original = Self.pattern(256, 256)
        let generated = Self.pattern(Int(plan.workCanvas.width), Int(plan.workCanvas.height), salt: 99)
        let result = try ExtendCanvas.finish(original: original, generated: generated, geometry: geometry)
        let width = Int(geometry.finalSize.width), height = Int(geometry.finalSize.height)
        XCTAssertEqual([result.width, result.height], [width, height])

        let out = Self.rgba(result)
        let keptWidth = Int(geometry.originalRect.width), originX = Int(geometry.originalRect.minX)
        let scaled = try XCTUnwrap(Compositor.rgbaBuffer(of: original, width: keptWidth, height: height))
        let ramp = Int(Double(plan.ramp) * half) // the ramp at the output's scale, on the left and right only
        for row in 0..<height {
            for col in ramp..<(keptWidth - ramp) {
                let outIndex = (row * width + originX + col) * 4, keptIndex = (row * keptWidth + col) * 4
                XCTAssertEqual(Array(out[outIndex..<outIndex + 4]), Array(scaled[keptIndex..<keptIndex + 4]),
                               "the original's pixel at \(col), \(row)")
            }
        }
        let strip = Self.rgba(try XCTUnwrap(Compositor.image(
            from: try XCTUnwrap(Compositor.rgbaBuffer(of: generated, width: width, height: height)),
            width: width, height: height)))
        XCTAssertEqual(Array(out[0..<4]), Array(strip[0..<4]), "the model's canvas in the strip")
    }

    func testFinishRefusesAModelCanvasOfTheWrongSize() throws {
        let geometry = try geometry(512, 512, .wider)
        let original = JobRunnerTests.solid(512, 512, red: 1, green: 0, blue: 0)
        XCTAssertThrowsError(try ExtendCanvas.finish(original: original, generated: original, geometry: geometry)) {
            XCTAssertEqual($0 as? CompositeError, .failed)
        }
    }
}
