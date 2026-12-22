import CoreGraphics
import Foundation

/// One fill, fully decided: which inpainter, the crop and its mask (the same size; white = fill).
public struct InpaintRequest: Sendable {
    public var variant: ModelVariant
    /// The models root: the variant's component is installed below it.
    public var modelDirectory: URL
    public var image: CGImage
    public var mask: CGImage

    public init(variant: ModelVariant, modelDirectory: URL, image: CGImage, mask: CGImage) {
        self.variant = variant
        self.modelDirectory = modelDirectory
        self.image = image
        self.mask = mask
    }
}

/// Fills a masked area from its surroundings (LaMa, for Remove). Implementations return an image the size of the
/// request's, honour Task cancellation (throwing `CancellationError`) and never download anything.
public protocol InpaintEngine: Sendable {
    func inpaint(_ request: InpaintRequest) async throws -> CGImage

    /// Frees the model kept loaded between runs, after a run in progress finishes.
    func releaseMemory() async
}

/// For a runner without an inpainter: Remove stays on FLUX (it is never chosen, since its model is never present).
public struct NoInpaintEngine: InpaintEngine {
    public init() {}
    public func inpaint(_ request: InpaintRequest) async throws -> CGImage { throw CancellationError() }
    public func releaseMemory() async {}
}
