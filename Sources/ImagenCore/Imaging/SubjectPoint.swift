import CoreGraphics
import Foundation
import Vision

/// Where Select subject clicks: the centre of the most confident salient object Apple Vision finds in the image, on
/// this Mac (nothing leaves it), in image pixels with a top-left origin; the image's centre when Vision finds nothing
/// or fails.
public enum SubjectPoint {
    /// Runs off the calling thread.
    public static func find(in image: CGImage) async -> CGPoint {
        await Task.detached(priority: .userInitiated) { detect(image) }.value
    }

    static func detect(_ image: CGImage) -> CGPoint {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        var boxes: [(box: CGRect, confidence: Float)] = []
        if (try? handler.perform([request])) != nil {
            boxes = (request.results ?? []).flatMap { $0.salientObjects ?? [] }
                .map { (box: $0.boundingBox, confidence: $0.confidence) }
        }
        return point(from: boxes, width: image.width, height: image.height)
    }

    /// The most confident box's centre (Vision's normalized, bottom-left boxes) in top-left pixels, else the centre.
    static func point(from boxes: [(box: CGRect, confidence: Float)], width: Int, height: Int) -> CGPoint {
        let size = CGSize(width: width, height: height)
        guard let best = boxes.filter({ !$0.box.isNull && $0.box.width > 0 && $0.box.height > 0 })
            .max(by: { $0.confidence < $1.confidence }) else {
            return CGPoint(x: size.width / 2, y: size.height / 2)
        }
        return CGPoint(x: min(max(best.box.midX, 0), 1) * size.width,
                       y: (1 - min(max(best.box.midY, 0), 1)) * size.height)
    }
}
