import CoreGraphics
import XCTest
@testable import ImagenCore

final class PixelArtTests: XCTestCase {
    /// A width × height image where every pixel has its own colour (so any averaging or smoothing shows).
    private func gradient(width: Int, height: Int) throws -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let index = (row * width + column) * 4
                bytes[index] = UInt8((column * 7 + row) % 256)
                bytes[index + 1] = UInt8((row * 5 + column * 3) % 256)
                bytes[index + 2] = UInt8((column * row) % 256)
            }
        }
        return try XCTUnwrap(PixelArt.makeImage(bytes, width: width, height: height))
    }

    func testOutputKeepsTheSizeAndEveryBlockIsOneColour() throws {
        let image = try gradient(width: 96, height: 64)
        for factor in [4, 8, 7] {
            let out = PixelArt.pixelate(image, factor: factor)
            XCTAssertEqual([out.width, out.height], [96, 64])
            let pixels = try XCTUnwrap(PixelArt.rgba(out))
            for blockY in stride(from: 0, to: 64, by: factor) {
                for blockX in stride(from: 0, to: 96, by: factor) {
                    let first = Array(pixels[(blockY * 96 + blockX) * 4 ..< (blockY * 96 + blockX) * 4 + 4])
                    for row in blockY..<min(blockY + factor, 64) {
                        for column in blockX..<min(blockX + factor, 96) {
                            let index = (row * 96 + column) * 4
                            XCTAssertEqual(Array(pixels[index ..< index + 4]), first, "factor \(factor) block \(blockX),\(blockY)")
                        }
                    }
                }
            }
        }
    }

    func testABlockTakesAPixelFromTheImageNotABlend() throws {
        let image = try gradient(width: 16, height: 16)
        let source = try XCTUnwrap(PixelArt.rgba(image))
        let out = try XCTUnwrap(PixelArt.rgba(PixelArt.pixelate(image, factor: 8)))
        let centre = (4 * 16 + 4) * 4
        XCTAssertEqual(Array(out[0..<4]), Array(source[centre ..< centre + 4]), "nearest neighbour: the block's centre")
    }

    func testFactorOneKeepsEveryPixel() throws {
        let image = try gradient(width: 20, height: 12)
        XCTAssertEqual(PixelArt.rgba(PixelArt.pixelate(image, factor: 1)), PixelArt.rgba(image))
    }

    func testFactorMakesTheShortSideAbout128AndDividesTheImage() {
        XCTAssertEqual(PixelArt.factor(width: 1024, height: 1024), 8)
        XCTAssertEqual(PixelArt.factor(width: 2048, height: 2048), 16)
        XCTAssertEqual(PixelArt.factor(width: 768, height: 768), 6)
        XCTAssertEqual(PixelArt.factor(width: 512, height: 512), 4, "at least 4")
        for (width, height) in [(1216, 832), (832, 1216), (2432, 1664), (912, 624), (1824, 1248), (1536, 1536)] {
            let factor = PixelArt.factor(width: width, height: height)
            XCTAssertGreaterThanOrEqual(factor, 4)
            XCTAssertEqual(width % factor, 0, "\(width)x\(height)")
            XCTAssertEqual(height % factor, 0, "\(width)x\(height)")
            XCTAssertLessThanOrEqual(abs(min(width, height) / factor - 128), 40, "\(width)x\(height) → \(factor)")
        }
    }

    func testOnlyPixelArtCreateAndInstructArePixelated() {
        for task in ImageTask.allCases {
            for style in Style.allCases {
                XCTAssertEqual(PixelArt.applies(style: style, task: task),
                               style == .pixelArt && (task == .create || task == .instruct), "\(style) \(task)")
            }
        }
    }

    func testPixelatingA2048SquareIsQuick() throws {
        let image = try gradient(width: 2048, height: 2048)
        let factor = PixelArt.factor(width: 2048, height: 2048)
        let start = Date()
        let out = PixelArt.pixelate(image, factor: factor)
        let seconds = Date().timeIntervalSince(start)
        print("PixelArt.pixelate 2048x2048, factor \(factor): \(String(format: "%.3f", seconds)) s")
        XCTAssertEqual([out.width, out.height], [2048, 2048])
        XCTAssertLessThan(seconds, 5)
    }

    func testPixelatingStopsWhenCancelled() async throws {
        let image = try gradient(width: 1024, height: 1024)
        let task = Task.detached { () -> CGImage in
            while !Task.isCancelled { await Task.yield() }
            return PixelArt.pixelate(image, factor: 8)
        }
        task.cancel()
        let out = await task.value
        // A cancelled run gives up at the first block row and hands the image back untouched.
        XCTAssertTrue(out === image)
    }
}
