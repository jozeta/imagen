import CoreGraphics
import Foundation
import ImagenCore

/// `(step, total)` after each denoising step.
typealias StepProgress = @Sendable (Int, Int) -> Void

/// The settings every kind of run shares.
struct Generation: Sendable {
    var prompt: String
    var width: Int
    var height: Int
    var steps: Int
    var seed: UInt64
}

/// What the engine needs from one loaded model pipeline. `PackagePipeline` drives flux-2-swift-mlx; tests use a fake.
protocol PipelineDriving: AnyObject, Sendable {
    func textToImage(_ generation: Generation, progress: @escaping StepProgress) async throws -> CGImage
    /// Repaints where `mask` is white; `image` and `mask` have the output size, pixels outside the mask are kept.
    func inpaint(_ generation: Generation, image: CGImage, mask: CGImage,
                 progress: @escaping StepProgress) async throws -> CGImage
    func instruct(_ generation: Generation, image: CGImage, progress: @escaping StepProgress) async throws -> CGImage
    /// Frees the models. A generation in progress stops at its next step and throws.
    func unload() async
}

/// Everything needed to build the pipeline for one variant.
struct PipelineSetup: Equatable, Sendable {
    var variantID: String
    var quantization: Quantization
    /// The models root: the package looks for the transformer and VAE below it.
    var modelsRoot: URL
    /// The variant's Qwen3 text encoder folder, passed to the package so it never picks or downloads one itself.
    var textEncoderDirectory: URL
}

typealias PipelineFactory = @Sendable (PipelineSetup) throws -> PipelineDriving

public enum MLXEngineError: Error, Equatable, LocalizedError {
    /// A file of the variant is missing or unverified; the package is never asked, so it can't download.
    case modelsMissing(variantID: String)
    case noTextEncoder(variantID: String)
    /// Width and height must be positive multiples of 16.
    case invalidSize(width: Int, height: Int)
    /// The input image or mask doesn't have the request's width × height.
    case inputSizeMismatch
    /// The mask could not be feathered.
    case maskUnusable
    case unexpectedOutputSize(width: Int, height: Int)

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
        }
    }
}
