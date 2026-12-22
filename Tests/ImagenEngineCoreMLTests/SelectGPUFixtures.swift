import CoreGraphics
import CoreML
import CoreVideo
import Foundation
import ImageIO
@testable import ImagenCore
@testable import ImagenEngineCoreML
import XCTest

/// A generated test image: grey noise with a red disc (r = 120 at 300, 300) and a blue rectangle (260 × 160 at
/// 700, 380), scaled to the image's size.
struct Shapes {
    struct Shape {
        let name: String
        let centre: CGPoint
        let pixels: [Bool]
    }

    let width: Int
    let height: Int
    let image: CGImage
    let shapes: [Shape]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        let scale = Double(width) / 1024
        let disc = (centre: CGPoint(x: 300 * scale, y: 300 * scale), radius: 120 * scale)
        let box = CGRect(x: 700 * scale - 130 * scale, y: 380 * scale - 80 * scale, width: 260 * scale, height: 160 * scale)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        var discPixels = [Bool](repeating: false, count: width * height)
        var boxPixels = discPixels
        var seed: UInt64 = 7
        for row in 0..<height {
            for col in 0..<width {
                let index = row * width + col
                let point = CGPoint(x: Double(col) + 0.5, y: Double(row) + 0.5)
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let grey = UInt8(100 + Int(seed >> 59))
                var colour = (grey, grey, grey)
                if hypot(point.x - disc.centre.x, point.y - disc.centre.y) <= disc.radius {
                    colour = (220, 30, 30)
                    discPixels[index] = true
                } else if box.contains(point) {
                    colour = (30, 60, 220)
                    boxPixels[index] = true
                }
                pixels[index * 4] = colour.0
                pixels[index * 4 + 1] = colour.1
                pixels[index * 4 + 2] = colour.2
            }
        }
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        image = context.makeImage()!
        shapes = [Shape(name: "disc", centre: disc.centre, pixels: discPixels),
                  Shape(name: "rectangle", centre: CGPoint(x: box.midX, y: box.midY), pixels: boxPixels)]
    }

    /// Intersection over union of a raster (255 = in) and a shape.
    static func iou(_ mask: [UInt8], _ shape: [Bool]) -> Double {
        var both = 0, either = 0
        for index in shape.indices {
            let inMask = mask[index] == 255
            if inMask && shape[index] { both += 1 }
            if inMask || shape[index] { either += 1 }
        }
        return either == 0 ? 0 : Double(both) / Double(either)
    }

    /// The image with the mask tinted over it, as PNG data.
    static func overlay(_ image: CGImage, _ mask: [UInt8]) throws -> Data {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        for index in 0..<(width * height) where mask[index] == 255 {
            bytes[index * 4] = UInt8((Int(bytes[index * 4]) + 40) / 2)
            bytes[index * 4 + 1] = UInt8((Int(bytes[index * 4 + 1]) + 200) / 2)
            bytes[index * 4 + 2] = UInt8((Int(bytes[index * 4 + 2]) + 255) / 2)
        }
        let tinted = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, tinted, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}

extension Data {
    func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(to: url, options: .atomic)
    }
}

/// Counts the encodes of the real models.
final class CountingSAMModels: SAMModels {
    private let models: SAMModels
    private let encodes: Counter

    init(_ models: SAMModels, encodes: Counter) {
        self.models = models
        self.encodes = encodes
    }

    func encode(_ pixels: CVPixelBuffer) throws -> SAMEmbedding {
        encodes.add()
        return try models.encode(pixels)
    }

    func decode(_ embedding: SAMEmbedding, promptPoint: CGPoint) throws -> SAMDecoded {
        try models.decode(embedding, promptPoint: promptPoint)
    }

    func reload(_ part: SAMPart, units: MLComputeUnits) throws {
        try models.reload(part, units: units)
    }
}

/// FLUX never runs for a click.
struct NoImageEngine: ImageEngine {
    func run(_ request: EngineRequest, progress: @Sendable (Double) -> Void) async throws -> CGImage {
        XCTFail("FLUX ran for a click")
        throw CancellationError()
    }

    func improve(_ request: ImproveRequest, onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        XCTFail("Improve ran for a click")
        throw CancellationError()
    }

    func releaseMemory() async {}
}

/// The upscaler never runs for a click.
struct NoUpscaleEngine: UpscaleEngine {
    func upscale(_ request: UpscaleRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage {
        XCTFail("the upscaler ran for a click")
        throw CancellationError()
    }

    func releaseMemory() async {}
}
