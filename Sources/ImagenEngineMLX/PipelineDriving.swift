import CoreGraphics
import Foundation
import ImagenCore
import os

/// `(step, total)` after each denoising step.
typealias StepProgress = @Sendable (Int, Int) -> Void

/// The settings every kind of run shares.
struct Generation: Sendable {
    var prompt: String
    var width: Int
    var height: Int
    var steps: Int
    var seed: UInt64
    /// Set when the job is cancelled; the pipeline acts on it from inside its own step callback.
    var cancel = CancelSignal()
}

/// A cancel request, set from the Task's cancellation handler and read on the generation's own path.
///
/// The handler only sets this flag: it never touches the package's pipeline, which isn't safe to change while a
/// generation runs on another task.
final class CancelSignal: Sendable {
    private let requested = OSAllocatedUnfairLock(initialState: false)

    var isRequested: Bool { requested.withLock { $0 } }

    func request() {
        requested.withLock { $0 = true }
    }

    /// Whether to unload the models in the callback after `step` of `total`. Never after the last step: the package
    /// decodes with the VAE right after it (`vae!`), and an unloaded VAE would crash; that run finishes and is dropped.
    func shouldUnload(afterStep step: Int, of total: Int) -> Bool {
        step < total && isRequested
    }
}

/// What the engine needs from one loaded model pipeline. `PackagePipeline` drives flux-2-swift-mlx; tests use a fake.
protocol PipelineDriving: AnyObject, Sendable {
    func textToImage(_ generation: Generation, progress: @escaping StepProgress) async throws -> CGImage
    /// Repaints where `mask` is white; `image` and `mask` have the output size, pixels outside the mask are kept.
    func inpaint(_ generation: Generation, image: CGImage, mask: CGImage,
                 progress: @escaping StepProgress) async throws -> CGImage
    func instruct(_ generation: Generation, image: CGImage, progress: @escaping StepProgress) async throws -> CGImage
    /// Text to image guided by 1–3 reference images, in order ("image 1" first); the package scales each one above
    /// `maxReferencePixels` down (aspect kept). The output has the generation's size.
    func reference(_ generation: Generation, images: [CGImage], maxReferencePixels: Int,
                   progress: @escaping StepProgress) async throws -> CGImage
    /// Extend: draws new picture where `mask` is white on `canvas` (the source over grey noise; both the output size),
    /// guided by `reference` (any size); the kept area comes back as the canvas's pixels.
    func extend(_ generation: Generation, canvas: CGImage, mask: CGImage, reference: CGImage,
                progress: @escaping StepProgress) async throws -> CGImage
    /// Loads the variant's text encoder on its own and answers `improvement`, handing each raw chunk of the answer to
    /// `onChunk` (which returns false to stop); returns the raw answer so far. Leaves the encoder loaded: the host
    /// always follows with `unloadTextModel()`, whatever happened.
    func improve(_ improvement: Improvement, onChunk: @escaping @Sendable (String) -> Bool) async throws -> String
    /// Frees what `improve` loaded and puts back the memory settings it changed. Harmless when nothing is loaded.
    func unloadTextModel() async
    /// Frees the models. Called only when no generation is running on this pipeline (a cancelled generation frees
    /// them itself from its step callback; the host then awaits this before the next job).
    func unload() async
    /// The memory the loaded models hold, which `unload` would give back.
    var residentBytes: Int64 { get }
}

/// What the text encoder is asked for one ✨ Improve.
struct Improvement: Equatable, Sendable {
    var systemPrompt: String
    var prompt: String
    var maxTokens: Int
    var seed: UInt64
}

/// Everything needed to build the pipeline for one variant.
struct PipelineSetup: Equatable, Sendable {
    var variantID: String
    /// Which FLUX.2 model the package loads (Klein 4B or 9B) and the size of its Qwen3 text encoder.
    var family: ModelFamily
    var quantization: Quantization
    /// The models root: the package looks for the transformer and VAE below it.
    var modelsRoot: URL
    /// The variant's Qwen3 text encoder folder, passed to the package so it never picks or downloads one itself.
    var textEncoderDirectory: URL
}

typealias PipelineFactory = @Sendable (PipelineSetup) throws -> PipelineDriving

public enum MLXEngineError: Error, Equatable, LocalizedError, EngineFailure {
    /// A file of the variant is missing, or changed since its SHA-256 was checked; the package is never asked, so it
    /// can't download.
    case modelsMissing(variantID: String)
    case noTextEncoder(variantID: String)
    /// Width and height must be positive multiples of 16.
    case invalidSize(width: Int, height: Int)
    /// The input image or mask doesn't have the request's width × height.
    case inputSizeMismatch
    /// The mask could not be feathered.
    case maskUnusable
    case unexpectedOutputSize(width: Int, height: Int)
    /// The package takes 1 to 3 reference images (the count given).
    case referenceCount(Int)
    /// A model folder of the variant holds an entry the catalog doesn't list (`name`, relative to that folder): the
    /// package could load it beside or in place of the weights whose SHA-256 was checked.
    case unexpectedFile(variantID: String, name: String)

    public var isModelMissing: Bool {
        if case .modelsMissing = self { return true }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case let .modelsMissing(variantID):
            return "The model files for \(variantID) are missing or incomplete. Download the model again."
        case let .noTextEncoder(variantID):
            return "The model catalog lists no text encoder for \(variantID)."
        case let .invalidSize(width, height):
            return "The image size \(width)×\(height) can't be generated: both sides must be multiples of 16."
        case .inputSizeMismatch:
            return "The image to edit doesn't have the size the model was asked for."
        case .maskUnusable:
            return "The painted mask could not be prepared for the model."
        case let .unexpectedOutputSize(width, height):
            return "The model returned an image of \(width)×\(height), not the size it was asked for."
        case let .referenceCount(count):
            return "The model takes 1 to 3 reference images, not \(count)."
        case let .unexpectedFile(variantID, name):
            return "The model folder for \(variantID) holds \"\(name)\", which imagen didn't install or check. "
                + "Remove it from the models folder and try again."
        }
    }
}
