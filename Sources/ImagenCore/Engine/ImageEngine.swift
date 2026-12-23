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
    /// Extend: draw new picture where `mask` is white (255) on `canvas` (the source over grey noise), guided by
    /// `reference` (the pass's source; any size). `canvas` and `mask` have the request's width × height.
    case extend(canvas: CGImage, mask: CGImage, reference: CGImage)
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
    /// Added to the negative prompt of a model that uses one (Z-Image Base); others ignore it.
    public var avoid: [AvoidChoice] = []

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

/// One ✨ Improve prompt run, fully decided: whose text encoder, what it is told, and how long it may answer.
public struct ImproveRequest: Sendable, Equatable {
    /// The variant whose text encoder rewrites the prompt (every file of the variant is installed).
    public var variant: ModelVariant
    /// The models root: the variant's components are installed below it.
    public var modelDirectory: URL
    public var systemPrompt: String
    /// The user's text, trimmed.
    public var prompt: String
    public var maxTokens: Int
    public var seed: UInt64

    public init(variant: ModelVariant, modelDirectory: URL, systemPrompt: String, prompt: String, maxTokens: Int,
                seed: UInt64) {
        self.variant = variant
        self.modelDirectory = modelDirectory
        self.systemPrompt = systemPrompt
        self.prompt = prompt
        self.maxTokens = maxTokens
        self.seed = seed
    }
}

/// An engine's error that may mean the model's files aren't all in place (missing, or changed since their check). The
/// job runner reports such a failure as `JobError.modelMissing`, so the studio says to download the model again.
public protocol EngineFailure: Error {
    var isModelMissing: Bool { get }
}

/// Runs a model. Implementations report progress from 0 to 1, honour Task cancellation (throwing
/// `CancellationError`), and return an image of `width` × `height`. They never download anything.
public protocol ImageEngine: Sendable {
    func run(_ request: EngineRequest, progress: @Sendable (Double) -> Void) async throws -> CGImage

    /// Rewrites a prompt with the variant's text encoder alone (no image model is loaded for it), one job at a time
    /// with `run`. `onText` gets the cleaned answer so far (`PromptImprovement.cleaned`) each time it grows; returning
    /// false stops it. A stop or a cancelled Task throws `CancellationError`. Returns the cleaned answer; the encoder is
    /// unloaded before it returns, whatever happened.
    func improve(_ request: ImproveRequest, onText: @escaping @Sendable (String) -> Bool) async throws -> String

    /// Frees the model an engine keeps loaded between runs (the memory guard's peaks are for a fresh load, which
    /// already counts the weights). Waits for a run in progress, including a cancelled run's unload, to finish first.
    func releaseMemory() async

    /// The model the engine keeps loaded between runs and the memory it holds; nil when none is.
    func heldModel() async -> HeldModel?
}

extension ImageEngine {
    public func heldModel() async -> HeldModel? { nil }
}

/// The model an engine keeps loaded between runs: which variant from which models folder, and the bytes freeing it
/// would give back.
public struct HeldModel: Equatable, Sendable {
    public var variantID: String
    public var modelsRoot: URL
    public var bytes: Int64

    public init(variantID: String, modelsRoot: URL, bytes: Int64) {
        self.variantID = variantID
        self.modelsRoot = modelsRoot
        self.bytes = bytes
    }

    /// Whether a job loading `variantID` from `root` would reuse this model as it is.
    public func isModel(_ variantID: String, in root: URL) -> Bool {
        self.variantID == variantID && modelsRoot.standardizedFileURL.path == root.standardizedFileURL.path
    }
}
