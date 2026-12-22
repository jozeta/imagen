import CoreGraphics
import CoreML
import CoreVideo
@testable import ImagenEngineCoreML
import XCTest

/// SAM's encoder input: the image stretched to 1024², 32BGRA sRGB, over opaque mid-grey where it is transparent.
final class EncoderInputTests: XCTestCase {
    static func image(width: Int, height: Int, draw: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(ctx)
        return ctx.makeImage()!
    }

    /// (red, green, blue, alpha) at a pixel, top-left origin.
    static func pixel(_ buffer: CVPixelBuffer, _ column: Int, _ row: Int) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let start = base + row * CVPixelBufferGetBytesPerRow(buffer) + column * 4
        return [start[2], start[1], start[0], start[3]]
    }

    func testTheImageIsStretchedTo1024Square() throws {
        // Two pixels: red on the left, blue on the right.
        let image = Self.image(width: 2, height: 1) { ctx in
            ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
        }
        let buffer = try EncoderInput.pixelBuffer(image)
        XCTAssertEqual(CVPixelBufferGetWidth(buffer), 1024)
        XCTAssertEqual(CVPixelBufferGetHeight(buffer), 1024)
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32BGRA)
        for row in [0, 512, 1023] {
            XCTAssertEqual(Self.pixel(buffer, 100, row), [255, 0, 0, 255], "row \(row)")
            XCTAssertEqual(Self.pixel(buffer, 923, row), [0, 0, 255, 255], "row \(row)")
        }
    }

    func testTransparentPixelsAreMidGrey() throws {
        let image = Self.image(width: 40, height: 30) { _ in }
        let buffer = try EncoderInput.pixelBuffer(image)
        for (column, row) in [(0, 0), (512, 512), (1023, 1023)] {
            XCTAssertEqual(Self.pixel(buffer, column, row), [128, 128, 128, 255])
        }
    }

    func testTheTopRowStaysOnTop() throws {
        let image = Self.image(width: 4, height: 4) { ctx in
            ctx.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 3, width: 4, height: 1))   // CG's y up: the image's top row
        }
        let buffer = try EncoderInput.pixelBuffer(image)
        XCTAssertEqual(Self.pixel(buffer, 512, 10), [0, 255, 0, 255])
        XCTAssertEqual(Self.pixel(buffer, 512, 1000), [128, 128, 128, 255])
    }
}

/// SAM's outputs are read in logical order through their strides, whatever the element type.
final class SAMOutputReadingTests: XCTestCase {
    func testAPaddedArrayIsReadThroughItsStrides() throws {
        // 2 × 3 with rows padded to 4 elements.
        let storage = UnsafeMutablePointer<Float>.allocate(capacity: 8)
        defer { storage.deallocate() }
        for (index, value) in [1, 2, 3, -9, 4, 5, 6, -9].enumerated() { storage[index] = Float(value) }
        let array = try MLMultiArray(dataPointer: storage, shape: [2, 3], dataType: .float32, strides: [4, 1])
        XCTAssertEqual(try CoreMLSAMModels.floats(array), [1, 2, 3, 4, 5, 6])
    }

    func testFloat16IsRead() throws {
        let array = try MLMultiArray(shape: [1, 3], dataType: .float16)
        for index in 0..<3 { array[index] = NSNumber(value: Float(index) - 0.5) }
        XCTAssertEqual(try CoreMLSAMModels.floats(array), [-0.5, 0.5, 1.5])
    }
}
