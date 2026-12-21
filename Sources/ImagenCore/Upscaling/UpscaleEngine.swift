import CoreGraphics
import Foundation

/// One upscale, fully decided: which upscaler, the image and how much larger.
public struct UpscaleRequest: Sendable {
    public var variant: ModelVariant
    /// The models root: the variant's component is installed below it.
    public var modelDirectory: URL
    public var image: CGImage
    public var factor: UpscaleFactor

    public init(variant: ModelVariant, modelDirectory: URL, image: CGImage, factor: UpscaleFactor) {
        self.variant = variant
        self.modelDirectory = modelDirectory
        self.image = image
        self.factor = factor
    }
}

/// Runs an upscaling model. Implementations report progress from 0 to 1, honour Task cancellation (throwing
/// `CancellationError`), return an image `factor` times the source's size, and never download anything.
public protocol UpscaleEngine: Sendable {
    func upscale(_ request: UpscaleRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage

    /// Frees the model kept loaded between runs, after a run in progress finishes.
    func releaseMemory() async
}
