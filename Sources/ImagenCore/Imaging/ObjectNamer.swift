import CoreGraphics
import Foundation
import Vision

/// Names what was brushed for Remove with Apple's image classifier, on this Mac; nothing leaves it. The model is then
/// asked to "remove the <name>" (or "the object" when nothing is named): instruction edits take the brushed object out
/// cleanly, where filling the hole left the object's outline as a ghost (2026-12-22 spike).
public enum ObjectNamer {
    /// Labels below this confidence are not trusted.
    static let minimumConfidence: Float = 0.1
    /// The scene around an object rather than the object: naming these would ask the model to remove the background.
    static let sceneLabels: Set<String> = [
        "outdoor", "indoor", "sky", "blue_sky", "cloudy", "night_sky", "sunset_sunrise", "land", "water", "water_body",
        "liquid", "sand", "snow", "grass", "foliage", "plant", "mountain", "hill", "shore", "sea", "ocean", "lake",
        "river", "forest", "field", "ground", "road", "wall", "floor", "room", "interior_room", "material", "texture",
        "wood_processed", "textile", "light", "fog", "haze", "rocks", "rock", "cliff", "underwater",
    ]
    private static let maxLabelLength = 40

    /// The name of the main object in `image` (the brushed area with a little around it), or nil.
    public static func name(of image: CGImage) async -> String? {
        await Task.detached(priority: .userInitiated) { name(from: classify(image)) }.value
    }

    /// The first label, most confident first, that is trusted, not scene and plain (lowercase letters and underscores),
    /// with its underscores as spaces.
    static func name(from labels: [(String, Float)]) -> String? {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz_")
        let label = labels.sorted { $0.1 > $1.1 }.first { identifier, confidence in
            confidence >= minimumConfidence && !sceneLabels.contains(identifier) && !identifier.isEmpty
                && identifier.count <= maxLabelLength
                && identifier.unicodeScalars.allSatisfy { plain.contains($0) }
        }
        return label?.0.replacingOccurrences(of: "_", with: " ")
    }

    private static func classify(_ image: CGImage) -> [(String, Float)] {
        let request = VNClassifyImageRequest()
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).map { ($0.identifier, $0.confidence) }
    }
}
