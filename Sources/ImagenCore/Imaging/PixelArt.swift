import CoreGraphics

/// The Pixel art style's finish: the model alone draws a fine-grained picture, so the result is cut into square blocks
/// of one colour each (nearest neighbour down, then up by the same whole factor), about 128 blocks on the short side.
/// No palette reduction: the model already keeps to a few colours with the style's prompt.
public enum PixelArt {
    /// Only a new picture in the Pixel art style: Create, and Instruct (which redraws the whole image). Replace blends a
    /// patch into the photo through a feathered mask, so its blocks wouldn't line up with the rest; Remove has no style.
    public static func applies(style: Style, task: ImageTask) -> Bool {
        style == .pixelArt && (task == .create || task == .instruct)
    }

    /// The block size: near `short side / 128` and at least 4, preferring a size that divides both sides exactly (every
    /// work size is a multiple of 16, so one always does).
    public static func factor(width: Int, height: Int) -> Int {
        let target = max(4, Int((Double(min(width, height)) / 128).rounded()))
        let common = gcd(width, height)
        let divisors = (4...max(4, common)).filter { common % $0 == 0 }
        return divisors.min { lhs, rhs in
            let left = abs(lhs - target), right = abs(rhs - target)
            return left != right ? left < right : lhs > rhs
        } ?? target
    }

    /// Each `factor` × `factor` block (clipped at the edges) takes the colour of the pixel at its centre. The size stays
    /// the same; factor 1 keeps every pixel.
    public static func pixelate(_ image: CGImage, factor: Int) -> CGImage {
        let width = image.width, height = image.height
        guard factor > 1, var pixels = rgba(image) else { return image }
        let source = pixels
        for blockY in stride(from: 0, to: height, by: factor) {
            for blockX in stride(from: 0, to: width, by: factor) {
                let centreX = min(blockX + factor / 2, width - 1), centreY = min(blockY + factor / 2, height - 1)
                let from = (centreY * width + centreX) * 4
                for row in blockY..<min(blockY + factor, height) {
                    for column in blockX..<min(blockX + factor, width) {
                        let target = (row * width + column) * 4
                        pixels.replaceSubrange(target..<target + 4, with: source[from..<from + 4])
                    }
                }
            }
        }
        return makeImage(pixels, width: width, height: height) ?? image
    }

    /// The image as sRGB RGBA bytes (premultiplied alpha), row by row.
    static func rgba(_ image: CGImage) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = context(buffer.baseAddress, width: image.width, height: image.height) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? bytes : nil
    }

    static func makeImage(_ bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        var copy = bytes
        return copy.withUnsafeMutableBytes { buffer in
            context(buffer.baseAddress, width: width, height: height)?.makeImage()
        }
    }

    private static func context(_ data: UnsafeMutableRawPointer?, width: Int, height: Int) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func gcd(_ lhs: Int, _ rhs: Int) -> Int {
        rhs == 0 ? lhs : gcd(rhs, lhs % rhs)
    }
}
