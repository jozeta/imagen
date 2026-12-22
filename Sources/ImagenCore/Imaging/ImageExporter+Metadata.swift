import Foundation
import ImageIO

extension ImageExporter {
    /// The metadata `savePNG` wrote: `prompt` from the PNG Description, the other pairs from the Title's escaped
    /// `key=value` lines. Empty for a file that isn't readable or has none. Untrusted: a file can say anything.
    public static func metadata(at url: URL) -> [String: String] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any] else { return [:] }
        var pairs: [String: String] = [:]
        if let prompt = png[kCGImagePropertyPNGDescription] as? String { pairs["prompt"] = prompt }
        for line in (png[kCGImagePropertyPNGTitle] as? String ?? "").split(separator: "\n", omittingEmptySubsequences: true) {
            guard let (key, value) = pair(String(line)) else { continue }
            pairs[key] = value
        }
        return pairs
    }

    /// One `key=value` line split at its one unescaped `=`, both sides unescaped; nil when there isn't exactly one.
    private static func pair(_ line: String) -> (String, String)? {
        var parts = [""], escaped = false
        for scalar in line.unicodeScalars {
            if escaped {
                switch scalar {
                case "n": parts[parts.count - 1] += "\n"
                case "r": parts[parts.count - 1] += "\r"
                default: parts[parts.count - 1].unicodeScalars.append(scalar)
                }
                escaped = false
            } else if scalar == "\\" {
                escaped = true
            } else if scalar == "=" {
                parts.append("")
            } else {
                parts[parts.count - 1].unicodeScalars.append(scalar)
            }
        }
        guard parts.count == 2, !escaped else { return nil }
        return (parts[0], parts[1])
    }
}
