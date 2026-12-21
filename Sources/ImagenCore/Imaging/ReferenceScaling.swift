import CoreGraphics
import Foundation

/// Reference images are scaled to at most half a megapixel before they reach the engine, on every tier: identity
/// holds as well as at 1 MP and three references take about half the time (post-M1 spike).
public enum ReferenceScaling {
    /// 0.5 MP, the package's `maxReferencePixels` the app uses.
    public static let maxPixels = 524_288
    /// The package takes 1 to 3 references.
    public static let maxCount = 3
    /// The package floors each side of a reference to a multiple of 32 (32 at least); doing it here keeps the
    /// pixel budget exact.
    static let multiple = 32

    /// The image within `maxPixels`, keeping its aspect ratio, with both sides multiples of 32. A smaller image is
    /// not scaled up, except a side under 32 px. An extreme panorama keeps a short side of 32 and gives up length to
    /// stay within the budget. Returns the image itself when its size already fits (and, should drawing fail, which
    /// a valid size never does).
    public static func scaled(_ image: CGImage, maxPixels: Int = maxPixels) -> CGImage {
        let size = targetSize(width: image.width, height: image.height, maxPixels: maxPixels)
        guard size.width != image.width || size.height != image.height else { return image }
        return Scaler.rgba(image, size: CGSize(width: size.width, height: size.height)) ?? image
    }

    static func targetSize(width: Int, height: Int, maxPixels: Int) -> (width: Int, height: Int) {
        let (sourceWidth, sourceHeight) = (Double(max(width, 1)), Double(max(height, 1)))
        let scale = min(1, (Double(maxPixels) / (sourceWidth * sourceHeight)).squareRoot())
        var newWidth = floored(sourceWidth * scale), newHeight = floored(sourceHeight * scale)
        // A short side raised to 32 can take the area over the budget: shorten the long side instead.
        if newWidth * newHeight > maxPixels {
            if newWidth >= newHeight {
                newWidth = max(multiple, maxPixels / newHeight / multiple * multiple)
            } else {
                newHeight = max(multiple, maxPixels / newWidth / multiple * multiple)
            }
        }
        return (newWidth, newHeight)
    }

    private static func floored(_ value: Double) -> Int {
        max(multiple, Int(value) / multiple * multiple)
    }
}
