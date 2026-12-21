import Accelerate
import CoreGraphics

public enum CompositeError: Error, Equatable {
    /// The patch could not be blended into the original.
    case failed
}

/// Picks the region to send to the model and blends the model's patch back into the full-resolution original.
public enum Compositor {
    /// Smallest crop side; where the image itself is smaller than this on a side, that side is the whole image.
    static let minimumCrop: CGFloat = 64
    static let alignment: CGFloat = 16

    /// The crop around the mask: bounds grown by `margin × longer side` on every side, clamped to the image, its short side
    /// widened to at least a quarter of its long side (and both to at least 64) where the image allows, then rounded outward
    /// to multiples of 16. A long, thin crop would otherwise need its short side scaled up past the model's pixel budget.
    /// Where the image size is not a multiple of 16 (or is under 64) on a side, the crop is clamped to the image edge on that
    /// side, so only the far edge can be unaligned.
    public static func cropRect(maskBounds: CGRect, imageSize: CGSize, margin: CGFloat = 0.25) -> CGRect {
        let grow = margin * max(maskBounds.width, maskBounds.height)
        let rect = maskBounds.insetBy(dx: -grow, dy: -grow)
        let clamped = rect.intersection(CGRect(origin: .zero, size: imageSize))
        let shortest = clamped.isNull ? 0 : max(clamped.width, clamped.height) / 4
        let horizontal = axis(low: rect.minX, high: rect.maxX, limit: imageSize.width, shortest: shortest)
        let vertical = axis(low: rect.minY, high: rect.maxY, limit: imageSize.height, shortest: shortest)
        return CGRect(x: horizontal.low, y: vertical.low, width: horizontal.high - horizontal.low, height: vertical.high - vertical.low)
    }

    private static func axis(low rawLow: CGFloat, high rawHigh: CGFloat, limit: CGFloat,
                             shortest: CGFloat) -> (low: CGFloat, high: CGFloat) {
        var low = max(0, rawLow), high = min(limit, rawHigh)
        let minimum = min(max(minimumCrop, shortest), limit)
        if high - low < minimum {
            let centre = (low + high) / 2
            low = max(0, min(centre - minimum / 2, limit - minimum))
            high = low + minimum
        }
        low = (low / alignment).rounded(.down) * alignment
        high = min(limit, (high / alignment).rounded(.up) * alignment)
        return (low, high)
    }

    /// The size to generate at: about `side²` pixels, the crop's aspect ratio, both sides multiples of 16, and never larger
    /// than the crop (rounded down to a multiple of 16, at least 16).
    public static func modelSize(for crop: CGSize, side: Int) -> CGSize {
        guard crop.width > 0, crop.height > 0 else { return CGSize(width: 16, height: 16) }
        let budget = Double(side) * Double(side)
        let scale = min(1, (budget / (Double(crop.width) * Double(crop.height))).squareRoot())
        func fit(_ length: CGFloat, limit: CGFloat) -> CGFloat {
            let rounded = (Double(length) * scale / 16).rounded(.down) * 16
            return CGFloat(min(max(16, rounded), max(16, (Double(limit) / 16).rounded(.down) * 16)))
        }
        return CGSize(width: fit(crop.width, limit: crop.width), height: fit(crop.height, limit: crop.height))
    }

    /// The smallest side the model is run at; a smaller size is scaled up to it.
    public static let minimumModelSide = 256
    /// Source images under this size on a side are not edited at all.
    public static let minimumSourceSide = 64

    /// `size` scaled up (aspect kept, sides rounded up to multiples of 16) so that its short side is at least
    /// `minimumModelSide`; unchanged when it already is. Nil when that would take it over the `side²` pixel budget.
    public static func upscaledForModel(_ size: CGSize, side: Int) -> CGSize? {
        let floor = CGFloat(minimumModelSide)
        let short = min(size.width, size.height)
        guard short > 0 else { return nil }
        guard short < floor else { return size }
        let scale = floor / short
        func up(_ length: CGFloat) -> CGFloat { max(floor, (length * scale / 16).rounded(.up) * 16) }
        let result = CGSize(width: up(size.width), height: up(size.height))
        return Double(result.width) * Double(result.height) <= Double(side) * Double(side) ? result : nil
    }

    /// Blends `patch` (scaled to `crop` if it has another size) into `original` where `mask` is set, with a soft edge.
    /// Works in 8-bit RGBA sRGB and writes only pixels whose feathered mask is above zero, which lie within `featherPixels`
    /// of the mask, so every other pixel is byte-identical to the original. Throws `CompositeError.failed` when nothing can be
    /// blended (the crop does not lie inside the image, `mask` is not the size of `original`, or a bitmap cannot be
    /// drawn) rather than returning the original unchanged.
    public static func blend(original: CGImage, patch: CGImage, at crop: CGRect, mask: CGImage,
                             featherPixels: CGFloat) throws -> CGImage {
        let width = original.width, height = original.height
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let area = crop.integral
        let cropWidth = Int(area.width), cropHeight = Int(area.height)
        // The mask covers the whole original (the crop's place in it is `crop`), and the crop lies inside the image.
        guard mask.width == width, mask.height == height, bounds.contains(area),
              cropWidth > 0, cropHeight > 0, var output = rgbaBuffer(of: original, width: width, height: height) else {
            throw CompositeError.failed
        }
        let feather = max(0, Int(featherPixels.rounded(.up)))
        let alpha = featheredMask(mask, area: area, feather: feather)
        let patchPixels = rgbaBuffer(of: patch, width: cropWidth, height: cropHeight)
        guard let alpha, let patchPixels else { throw CompositeError.failed }
        let stride = width * 4
        let originX = Int(area.minX), originY = Int(area.minY)
        output.withUnsafeMutableBytes { out in
            patchPixels.withUnsafeBytes { src in
                for row in 0..<cropHeight {
                    let outBase = (originY + row) * stride + originX * 4
                    let srcBase = row * cropWidth * 4
                    for column in 0..<cropWidth {
                        let weight = Int(alpha[row * cropWidth + column])
                        guard weight > 0 else { continue }
                        for channel in 0..<4 {
                            let old = Int(out[outBase + column * 4 + channel])
                            let new = Int(src[srcBase + column * 4 + channel])
                            out[outBase + column * 4 + channel] = UInt8((old * (255 - weight) + new * weight + 127) / 255)
                        }
                    }
                }
            }
        }
        guard let result = image(from: output, width: width, height: height) else { throw CompositeError.failed }
        return result
    }

    // MARK: - Helpers

    private static func rgbaContext(width: Int, height: Int, data: UnsafeMutableRawPointer?) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// `image` drawn (scaled to fit) into 8-bit RGBA sRGB, rows top to bottom.
    static func rgbaBuffer(of image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = rgbaContext(width: width, height: height, data: buffer.baseAddress) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? bytes : nil
    }

    /// An image of 8-bit RGBA sRGB bytes, rows top to bottom.
    static func image(from bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        var copy = bytes
        return copy.withUnsafeMutableBytes { rgbaContext(width: width, height: height, data: $0.baseAddress)?.makeImage() }
    }

    /// The mask inside `area`, softened by two box blurs whose radii add up to `feather` pixels (close to a Gaussian),
    /// so a value above zero never lies further than `feather` pixels from the mask.
    private static func featheredMask(_ mask: CGImage, area: CGRect, feather: Int) -> [UInt8]? {
        let width = Int(area.width), height = Int(area.height)
        var source = [UInt8](repeating: 0, count: width * height)
        let drawn = source.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = Mask.greyContext(width: width, height: height, data: buffer.baseAddress) else { return false }
            // Bring the area's top left corner to the context's top left corner.
            ctx.draw(mask, in: CGRect(x: -area.minX, y: area.maxY - CGFloat(mask.height),
                                      width: CGFloat(mask.width), height: CGFloat(mask.height)))
            return true
        }
        guard drawn else { return nil }
        guard feather > 0 else { return source }
        // Each box blur of radius r reaches r pixels, so the two radii add up to exactly `feather`.
        let firstReach = (feather + 1) / 2, secondReach = feather / 2
        var scratch = [UInt8](repeating: 0, count: width * height)
        var result = [UInt8](repeating: 0, count: width * height)
        let firstKernel = UInt32(firstReach * 2 + 1), secondKernel = UInt32(secondReach * 2 + 1)
        let failed = source.withUnsafeMutableBytes { src in
            scratch.withUnsafeMutableBytes { mid in
                result.withUnsafeMutableBytes { dst -> Bool in
                    var from = vImage_Buffer(data: src.baseAddress, height: vImagePixelCount(height),
                                             width: vImagePixelCount(width), rowBytes: width)
                    var between = vImage_Buffer(data: mid.baseAddress, height: vImagePixelCount(height),
                                                width: vImagePixelCount(width), rowBytes: width)
                    var into = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(height),
                                             width: vImagePixelCount(width), rowBytes: width)
                    let flags = vImage_Flags(kvImageEdgeExtend)
                    // A second pass of radius 0 would only copy, so a feather of 1 is one blur of radius 1.
                    if secondReach == 0 {
                        return vImageBoxConvolve_Planar8(&from, &into, nil, 0, 0, firstKernel, firstKernel, 0, flags) != kvImageNoError
                    }
                    return vImageBoxConvolve_Planar8(&from, &between, nil, 0, 0, firstKernel, firstKernel, 0, flags) != kvImageNoError
                        || vImageBoxConvolve_Planar8(&between, &into, nil, 0, 0, secondKernel, secondKernel, 0, flags) != kvImageNoError
                }
            }
        }
        return failed ? nil : result
    }
}
