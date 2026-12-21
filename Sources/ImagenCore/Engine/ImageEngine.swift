import CoreGraphics
import Foundation

/// What the model starts from.
public enum EngineInput: Sendable {
    /// Text to image.
    case text
    /// Repaint where `mask` is white (255). `image` and `mask` have the request's width × height.
    case inpaint(image: CGImage, mask: CGImage)
    /// Edit the whole image by instruction. `image` has the request's width × height.
    case instruct(image: CGImage)
    /// Text to image guided by 1–3 reference images, in the order the prompt's "image 1", "image 2"… refer to. Each
    /// is already scaled to at most `ReferenceScaling.maxPixels`; their sizes are independent of the request's.
    case reference(images: [CGImage])
}

/// One model run, fully decided: which variant at which pixel size, with what prompt, steps and seed.
public struct EngineRequest: Sendable {
    public var variant: ModelVariant
    /// The models root: the variant's components are installed below it.
    public var modelDirectory: URL
    public var input: EngineInput
    public var prompt: String
    public var width: Int
    public var height: Int
    public var steps: Int
    public var seed: UInt64

    public init(variant: ModelVariant, modelDirectory: URL, input: EngineInput, prompt: String, width: Int, height: Int,
                steps: Int, seed: UInt64) {
        self.variant = variant
        self.modelDirectory = modelDirectory
        self.input = input
        self.prompt = prompt
        self.width = width
        self.height = height
        self.steps = steps
        self.seed = seed
    }
}

/// Runs a model. Implementations report progress from 0 to 1, honour Task cancellation (throwing
/// `CancellationError`), and return an image of `width` × `height`. They never download anything.
public protocol ImageEngine: Sendable {
    func run(_ request: EngineRequest, progress: @Sendable (Double) -> Void) async throws -> CGImage

    /// Frees the model an engine keeps loaded between runs (the memory guard's peaks are for a fresh load, which
    /// already counts the weights). Waits for a run in progress, including a cancelled run's unload, to finish first.
    func releaseMemory() async
}
