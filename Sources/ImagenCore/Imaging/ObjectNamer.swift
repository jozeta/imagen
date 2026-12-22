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

    /// What Remove takes out of `brushed` (pixels, origin top left) in `source`: "person" when a person or a face found
    /// anywhere in the image overlaps it (or the search fails), else the classifier's name for the area, else "object".
    public static func name(in source: CGImage, brushed: CGRect) async -> String {
        await Task.detached(priority: .userInitiated) {
            let found = people(in: source)
            let area = brushed.insetBy(dx: -brushed.width * 0.1, dy: -brushed.height * 0.1)
                .intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height)).integral
            let labels = source.cropping(to: area).map(classify) ?? []
            return decide(labels: labels, people: found.boxes, brushed: brushed, detectionFailed: found.failed)
        }.value
    }

    /// The decision, apart from Vision: a person over the brush (boxes in pixels, origin top left) or a failed search
    /// wins; then a person, garment or body label; then the first plain object label; then "object".
    static func decide(labels: [(String, Float)], people: [CGRect], brushed: CGRect, detectionFailed: Bool) -> String {
        if detectionFailed || people.contains(where: { $0.intersects(brushed) }) { return personName }
        return name(from: labels) ?? ProfilePreset.removeFallbackTarget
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

    /// Every human body and face in `image`, in pixels (origin top left), each grown by a tenth so a hand or a sleeve
    /// at its edge still counts; `failed` when Vision couldn't look.
    private static func people(in image: CGImage) -> (boxes: [CGRect], failed: Bool) {
        let bodies = VNDetectHumanRectanglesRequest()
        bodies.upperBodyOnly = false
        let faces = VNDetectFaceRectanglesRequest()
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([bodies, faces])
        } catch {
            return ([], true)
        }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let found: [VNDetectedObjectObservation] = (bodies.results ?? []) + (faces.results ?? [])
        return (found.map { observation in
            let box = observation.boundingBox
            let rect = CGRect(x: box.minX * width, y: (1 - box.maxY) * height, width: box.width * width,
                              height: box.height * height)
            return rect.insetBy(dx: -rect.width * 0.1, dy: -rect.height * 0.1)
        }, false)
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
