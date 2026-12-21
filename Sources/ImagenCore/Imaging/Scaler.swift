import CoreGraphics

/// Redraws images at another size with high-quality interpolation.
enum Scaler {
    static func rgba(_ image: CGImage, size: CGSize) -> CGImage? {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        return draw(image, in: ctx, size: size)
    }

    static func grey(_ image: CGImage, size: CGSize) -> CGImage? {
        draw(image, in: Mask.greyContext(width: Int(size.width), height: Int(size.height), data: nil), size: size)
    }

    private static func draw(_ image: CGImage, in ctx: CGContext?, size: CGSize) -> CGImage? {
        guard let ctx else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(origin: .zero, size: size))
        return ctx.makeImage()
    }
}
