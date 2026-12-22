import CoreGraphics
import Foundation

/// The image clicks are made on, with the segmenter chosen for it. `key` identifies one opened image (the studio makes
/// a new one per open): the engine keeps the encoding of the latest key only.
public struct SegmentImage: Sendable {
    public var variant: ModelVariant
    /// The models root: the variant's component is installed below it.
    public var modelDirectory: URL
    public var image: CGImage
    public var key: UUID

    public init(variant: ModelVariant, modelDirectory: URL, image: CGImage, key: UUID) {
        self.variant = variant
        self.modelDirectory = modelDirectory
        self.image = image
        self.key = key
    }
}

/// One click: the image and the point, in image pixels (top-left origin).
public struct SegmentRequest: Sendable {
    public var image: SegmentImage
    public var point: CGPoint

    public init(image: SegmentImage, point: CGPoint) {
        self.image = image
        self.point = point
    }
}

/// Runs a click-to-select model (SAM). Implementations run one call at a time in arrival order, honour Task
/// cancellation (throwing `CancellationError`), and never download anything.
public protocol SegmentEngine: Sendable {
    /// Loads the model and encodes the image (a warm-up before the first click).
    func prepare(_ image: SegmentImage) async throws

    /// The outline under the click; encodes first when the image's key isn't the one kept. Nil when every candidate
    /// is empty.
    func segment(_ request: SegmentRequest) async throws -> RegionMask?

    /// Frees the loaded model and the kept encoding, after a call in progress finishes.
    func releaseMemory() async

    /// Returns once every call in progress or queued before it has returned, cancelled ones included (Core ML doesn't
    /// stop at once): FLUX never loads beside SAM.
    func waitUntilIdle() async
}
