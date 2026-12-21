import CoreGraphics
import Foundation
import ImageIO

public enum ImageLoadError: Error, Equatable {
    case notAnImage
    case tooLarge(pixels: Int, max: Int)
    case fileTooBig(bytes: Int64, max: Int64)
    case unreadable
}

/// Opens untrusted image files defensively: size and pixel limits are checked before anything is decoded.
public enum ImageLoader {
    /// Returns an 8-bit sRGB RGBA image with the EXIF orientation applied. A file with several frames (an animated GIF,
    /// a multi-page TIFF) opens as its first frame, index 0; the others are ignored.
    /// Symbolic links are followed first, so the limits apply to the file actually read; anything but a regular file
    /// (a folder, a pipe, a device) is not an image.
    public static func load(_ url: URL, maxPixels: Int = 100_000_000, maxBytes: Int64 = 300 << 20) throws -> CGImage {
        let file = url.resolvingSymlinksInPath()
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else {
            throw ImageLoadError.unreadable
        }
        guard values.isRegularFile == true, let bytes = values.fileSize else { throw ImageLoadError.notAnImage }
        let size = Int64(bytes)
        guard size <= maxBytes else { throw ImageLoadError.fileTooBig(bytes: size, max: maxBytes) }

        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              CGImageSourceGetType(source) != nil, CGImageSourceGetCount(source) > 0 else { throw ImageLoadError.notAnImage }

        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { throw ImageLoadError.unreadable }
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, pixels <= maxPixels else {
            throw ImageLoadError.tooLarge(pixels: overflow ? Int.max : pixels, max: maxPixels)
        }

        // The thumbnail path applies the orientation; the max size equals the full size, so nothing is scaled.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ImageLoadError.unreadable
        }
        return try normalize(decoded)
    }

    /// Redraws into an 8-bit premultiplied-alpha sRGB bitmap.
    private static func normalize(_ image: CGImage) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ImageLoadError.unreadable
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let result = ctx.makeImage() else { throw ImageLoadError.unreadable }
        return result
    }
}
