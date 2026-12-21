import CoreGraphics
import Foundation
import Vision

/// Finds faces in a reference image on this Mac (Apple Vision), for the content limits. Nothing leaves the Mac.
public enum FaceDetector {
    /// Whether the image shows at least one face. Runs off the calling thread. If Vision fails, the answer is yes,
    /// so the stricter limits apply rather than none.
    public static func containsFace(_ image: CGImage) async -> Bool {
        await Task.detached(priority: .userInitiated) { detect(image) }.value
    }

    static func detect(_ image: CGImage) -> Bool {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return true
        }
        return !(request.results ?? []).isEmpty
    }
}
