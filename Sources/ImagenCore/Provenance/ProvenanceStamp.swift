import CoreGraphics
import CryptoKit
import Foundation

/// Proof that this Mac's imagen made an image: an HMAC-SHA256, with the key from `ProvenanceKeyStore`, over the
/// image's size and its pixels drawn as 8-bit RGBA in sRGB. Saved as the PNG's `provenance` metadata (hex). The text
/// in a file is only a claim: `verify` recomputes it from the pixels, so a copied stamp or a changed pixel fails.
/// (docs/superpowers/specs/2026-12-22-uncensored-edits-design.md)
public enum ProvenanceStamp {
    /// The metadata key.
    public static let metadataKey = "provenance"
    /// The mark on an image made from a claimed but unproven one: it proves nothing, but keeps the claim's stricter
    /// content limits on everything made from it.
    public static let claimKey = "provenance-claim"

    /// The file's claim: its stamp, "" for a claim mark alone (never proves), nil for none.
    public static func claim(in metadata: [String: String]) -> String? {
        metadata[metadataKey] ?? (metadata[claimKey] != nil ? "" : nil)
    }
    private static let domain = Data("imagen-provenance-v1".utf8)

    /// Lowercase hex, or nil when the image can't be drawn.
    public static func sign(_ image: CGImage, key: SymmetricKey) -> String? {
        guard let message = message(image) else { return nil }
        return HMAC<SHA256>.authenticationCode(for: message, using: key).map { String(format: "%02x", $0) }.joined()
    }

    /// Exactly 64 lowercase hex digits, as `sign` writes it: anything else (from an untrusted file) is never decoded.
    public static func isWellFormed(_ stamp: String) -> Bool {
        stamp.utf8.count == 2 * SHA256.byteCount
            && stamp.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// Whether `stamp` is this key's HMAC of these pixels (compared in constant time).
    public static func verify(_ image: CGImage, stamp: String, key: SymmetricKey) -> Bool {
        guard isWellFormed(stamp), let code = bytes(hex: stamp), code.count == SHA256.byteCount, let message = message(image) else {
            return false
        }
        return HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: message, using: key)
    }

    /// The domain, width and height (big-endian UInt32s), then the RGBA8 pixels, premultiplied, in sRGB.
    private static func message(_ image: CGImage) -> Data? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.data else { return nil }
        var data = domain
        for value in [UInt32(width), UInt32(height)] { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        data.append(Data(bytes: pixels, count: width * height * 4))
        return data
    }

    private static func bytes(hex: String) -> Data? {
        let scalars = Array(hex.unicodeScalars)
        guard scalars.count.isMultiple(of: 2) else { return nil }
        var data = Data(capacity: scalars.count / 2)
        for index in stride(from: 0, to: scalars.count, by: 2) {
            guard let byte = UInt8(String(scalars[index]) + String(scalars[index + 1]), radix: 16) else { return nil }
            data.append(byte)
        }
        return data
    }
}
