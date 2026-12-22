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

    /// What Remove is told to take out when the brushed area shows a person, what a person wears or a body part:
    /// the whole person, never their clothes (content limits: Remove must not undress anyone).
    static let personName = "person"
    /// Label words (between underscores) that mean a person, a body part or a garment.
    static let personWords: Set<String> = [
        "people", "person", "adult", "child", "children", "baby", "kid", "man", "men", "woman", "women", "girl", "boy",
        "teen", "teenager", "face", "skin", "body", "torso", "chest", "breast", "leg", "legs", "arm", "arms", "hand",
        "hair", "portrait", "selfie", "bra", "skirt", "pants", "trousers", "jeans", "shorts", "jacket", "coat", "sweater",
        "suit", "uniform", "hoodie", "blouse", "top", "socks", "tights", "stockings", "vest", "robe", "gown", "nude",
    ]
    /// Label parts that mean a garment wherever they appear ("swimwear", "t_shirt", "nightdress").
    static let garmentParts = ["wear", "cloth", "shirt", "dress", "lingerie", "bikini", "swim", "costume", "apparel",
                               "garment", "bathing"]

    /// The name of the main object in `image` (the brushed area with a little around it), or nil.
    public static func name(of image: CGImage) async -> String? {
        await Task.detached(priority: .userInitiated) { name(from: classify(image)) }.value
    }

    /// `personName` when any trusted label means a person, a body part or a garment; otherwise the first label, most
    /// confident first, that is trusted, not scene and plain (lowercase letters and underscores), with its
    /// underscores as spaces.
    static func name(from labels: [(String, Float)]) -> String? {
        let trusted = labels.filter { $0.1 >= minimumConfidence }.map { $0.0.lowercased() }
        if trusted.contains(where: isPersonLabel) { return personName }
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz_")
        let label = labels.sorted { $0.1 > $1.1 }.first { identifier, confidence in
            confidence >= minimumConfidence && !sceneLabels.contains(identifier) && !identifier.isEmpty
                && identifier.count <= maxLabelLength
                && identifier.unicodeScalars.allSatisfy { plain.contains($0) }
        }
        return label?.0.replacingOccurrences(of: "_", with: " ")
    }

    static func isPersonLabel(_ label: String) -> Bool {
        label.split(separator: "_").contains { personWords.contains(String($0)) }
            || garmentParts.contains { label.contains($0) }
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
