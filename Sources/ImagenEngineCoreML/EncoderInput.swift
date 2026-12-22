import CoreGraphics
import CoreVideo
import ImagenCore

/// SAM's image encoder input, drawn by the app rather than Core ML's own scaling: the image stretched (not letterboxed)
/// to 1024 × 1024, 32BGRA in sRGB with high-quality interpolation, over opaque mid-grey (128) where it is transparent.
/// One colour conversion and alpha rule the app controls; mid-grey favours neither dark nor light objects.
enum EncoderInput {
    static let side = SegmentGeometry.encoderSide

    static func pixelBuffer(_ image: CGImage) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, side, side, kCVPixelFormatType_32BGRA, attributes,
                                  &created) == kCVReturnSuccess, let buffer = created else {
            throw CoreMLEngineError.encoderInput
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: side, height: side,
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                      | CGBitmapInfo.byteOrder32Little.rawValue) else {
            throw CoreMLEngineError.encoderInput
        }
        let grey = CGFloat(128) / 255
        ctx.setFillColor(CGColor(srgbRed: grey, green: grey, blue: grey, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return buffer
    }
}
