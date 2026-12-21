import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Generates small test images into a temp folder; nothing is committed.
final class ImageFixtures {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }

    static func rgbContext(width: Int, height: Int, bits: Int = 8, alpha: CGImageAlphaInfo = .premultipliedLast) -> CGContext {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue) else {
            fatalError("cannot create context")
        }
        return ctx
    }

    func write(_ image: CGImage, as type: UTType, name: String, properties: [CFString: Any] = [:]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        return url
    }

    func solid(width: Int, height: Int, bits: Int = 8, alpha: CGImageAlphaInfo = .premultipliedLast,
               red: CGFloat = 1, green: CGFloat = 0, blue: CGFloat = 0, alphaValue: CGFloat = 1) -> CGImage {
        let ctx = Self.rgbContext(width: width, height: height, bits: bits, alpha: alpha)
        ctx.setFillColor(red: red, green: green, blue: blue, alpha: alphaValue)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }
}
