import CoreGraphics
import Foundation
import ImagenCore

/// Where an installed Z-Image model's files are: one Hugging Face snapshot (`transformer/`, `text_encoder/`, `vae/`,
/// `tokenizer/`, `scheduler/`), checked by `ZImageHost` before a driver ever sees it, and how to load its transformer.
struct ZImageFolders: Equatable, Sendable {
    /// The text encoder, VAE and tokenizer (Turbo's snapshot).
    var snapshot: URL
    /// The folder whose `transformer/` (and `scheduler/`, when it has one) is loaded: the snapshot itself for Turbo, a
    /// model's own folder for Base and the realism fine-tune.
    var transformer: URL
    /// The bf16 transformer quantized to this many bits at load (the variant's `q4`/`q8`), or nil to keep it at bf16.
    var transformerBits: Int?
}

/// One text-to-image run, as the host passes it to a driver.
struct ZImageGeneration: Equatable, Sendable {
    var prompt: String
    var width: Int
    var height: Int
    var steps: Int
    var seed: UInt64
    /// Classifier-free guidance; 0 runs without it (Turbo).
    var guidance: Float = 0
    /// Only with guidance above 1.
    var negativePrompt: String?
    /// Image to image (Uncensored Replace): the crop, width × height, renoised to `strength` and made again.
    var source: CGImage?
    var strength: Float = 1
}

/// One loaded Z-Image model. `ZImageHost` calls it one run at a time; `ZImagePackageDriver` is the only real one.
protocol ZImageDriving: AnyObject, Sendable {
    /// Loads the model from the folders (the transformer at `transformerBits`). Throws, leaving nothing worth keeping.
    func load(_ folders: ZImageFolders) async throws
    /// Text to image. `onStep(step, total)` after each step; a cancelled Task stops between steps and throws
    /// `CancellationError`.
    func generate(_ generation: ZImageGeneration, onStep: @escaping @Sendable (Int, Int) -> Void) async throws -> CGImage
    /// Frees the model and MLX's cached buffers.
    func unload() async
    /// The memory the loaded model holds.
    var residentBytes: Int64 { get }
}

/// Why the Z-Image engine refused or failed a run.
public enum ZImageEngineError: Error, Equatable, LocalizedError, EngineFailure {
    /// Z-Image makes images from text only, and has no ✨ Improve.
    case unsupported
    /// A file of the variant isn't installed, or changed since its check.
    case modelsMissing(variantID: String)
    /// The model folder holds something the catalog doesn't list.
    case unexpectedFile(variantID: String, name: String)
    case invalidSize(width: Int, height: Int)
    case unexpectedOutputSize(width: Int, height: Int)
    /// The core returned pixels that don't make an image of the asked size.
    case badPixels

    public var isModelMissing: Bool {
        if case .modelsMissing = self { return true }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .unsupported: return "Z-Image makes images from text only."
        case let .modelsMissing(variantID): return "Model files are missing for \(variantID)."
        case let .unexpectedFile(variantID, name): return "Unexpected file in the \(variantID) model folder: \(name)."
        case let .invalidSize(width, height): return "Invalid image size \(width) × \(height)."
        case let .unexpectedOutputSize(width, height): return "The model returned an image of \(width) × \(height)."
        case .badPixels: return "The model returned an unreadable image."
        }
    }
}
