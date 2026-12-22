import CoreGraphics
import CoreML
import CoreVideo
import Foundation

/// LaMa as the pinned conversion compiled it: `image` (BGRA) and `mask` (one 8-bit channel, 255 = fill) in, `output`
/// (BGRA) out, all the same square side (800). Checked at load, so another model is refused before it runs.
final class CoreMLLaMaModel: FillModel, @unchecked Sendable {
    let side: Int
    private let model: MLModel

    init(compiledURL: URL, computeUnits: MLComputeUnits) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        model = try MLModel(contentsOf: compiledURL, configuration: configuration)
        let inputs = model.modelDescription.inputDescriptionsByName
        let outputs = model.modelDescription.outputDescriptionsByName
        guard inputs.count == 2,
              let image = inputs["image"]?.imageConstraint, image.pixelFormatType == kCVPixelFormatType_32BGRA,
              let mask = inputs["mask"]?.imageConstraint, mask.pixelFormatType == kCVPixelFormatType_OneComponent8,
              image.pixelsWide == image.pixelsHigh, mask.pixelsWide == image.pixelsWide,
              mask.pixelsHigh == image.pixelsHigh, image.pixelsWide >= 64 else {
            throw CoreMLEngineError.unexpectedModel("inputs")
        }
        guard let output = outputs["output"]?.imageConstraint, output.pixelsWide == image.pixelsWide,
              output.pixelsHigh == image.pixelsHigh else {
            throw CoreMLEngineError.unexpectedModel("output")
        }
        side = image.pixelsWide
    }

    func fill(image: CGImage, mask: [UInt8]) throws -> CGImage {
        guard mask.count == side * side, let imageBuffer = try Self.buffer(side, kCVPixelFormatType_32BGRA, draw: { context in
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }), let maskBuffer = try Self.maskBuffer(mask, side: side) else {
            throw CoreMLEngineError.unexpectedModel("input")
        }
        let features = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: imageBuffer),
                                                                    "mask": MLFeatureValue(pixelBuffer: maskBuffer)])
        guard let output = try model.prediction(from: features).featureValue(for: "output")?.imageBufferValue,
              let result = Self.image(from: output) else {
            throw CoreMLEngineError.unexpectedModel("no output")
        }
        return result
    }

    private static func buffer(_ side: Int, _ format: OSType, draw: (CGContext) -> Void) throws -> CVPixelBuffer? {
        var created: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, side, side, format, attributes, &created) == kCVReturnSuccess,
              let buffer = created else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: side, height: side,
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .high
        draw(context)
        return buffer
    }

    /// The mask's bytes copied row by row into a one-channel buffer (its rows may be padded).
    private static func maskBuffer(_ mask: [UInt8], side: Int) throws -> CVPixelBuffer? {
        var created: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_OneComponent8, attributes, &created)
                == kCVReturnSuccess, let buffer = created else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        mask.withUnsafeBytes { source in
            for row in 0..<side {
                (base + row * rowBytes).copyMemory(from: source.baseAddress! + row * side, byteCount: side)
            }
        }
        return buffer
    }

    /// A copy of a BGRA output buffer as an sRGB image.
    private static func image(from buffer: CVPixelBuffer) -> CGImage? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer),
                                      height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        return context.makeImage()
    }
}
