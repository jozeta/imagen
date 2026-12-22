import CoreGraphics
import Flux2Chains
import Flux2Core
import FluxTextEncoders
import Foundation
import ImagenCore
import MLX
import os

/// Generates images on this Mac's GPU with FLUX.2 Klein 4B or 9B through flux-2-swift-mlx.
///
/// Use one instance app-wide: the package keeps its model folders in process-wide settings, and the instance keeps
/// the last variant loaded between runs. Every file of the variant must be installed (`ModelStore.isInstalled`)
/// before a run; the package itself never downloads.
public struct MLXImageEngine: ImageEngine {
    private let host: PipelineHost

    public init(catalog: ModelCatalog = .bundled) {
        host = PipelineHost(catalog: catalog, factory: { try PackagePipeline.make($0) })
    }

    public func run(_ request: EngineRequest, progress: @Sendable (Double) -> Void) async throws -> CGImage {
        try await withoutActuallyEscaping(progress) { progress in
            try await host.run(request, progress: progress)
        }
    }

    /// `onText` escapes: the package calls it from a dispatch queue (`PackagePipeline.improve`).
    public func improve(_ request: ImproveRequest, onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        try await host.improve(request, onText: onText)
    }

    public func releaseMemory() async {
        await host.releaseMemory()
    }

    public func heldModel() async -> HeldModel? {
        await host.heldModel()
    }
}

/// Drives one `Flux2Pipeline`, set up as the engine spike's "How the app feeds the package" section says.
final class PackagePipeline: PipelineDriving {
    /// The package marks `Flux2Pipeline` `@unchecked Sendable`; `PipelineHost` runs one generation at a time on it.
    private let pipeline: Flux2Pipeline
    private let variantID: String
    /// The variant's Qwen3 folder, which ✨ Improve loads on its own.
    private let textEncoderDirectory: URL
    /// Which Qwen3 the folder holds (4B for Klein 4B, 8B for Klein 9B).
    private let encoderVariant: KleinVariant
    /// MLX's GPU cache limit from before Improve loaded the encoder (the package sets it to 512 MB process-wide).
    private let cacheLimitBeforeImprove = OSAllocatedUnfairLock<Int?>(initialState: nil)

    private init(_ pipeline: Flux2Pipeline, setup: PipelineSetup) {
        self.pipeline = pipeline
        variantID = setup.variantID
        textEncoderDirectory = setup.textEncoderDirectory
        encoderVariant = Self.encoder(setup.family)
    }

    /// Points the package at the models root, then builds the pipeline. Throws if the package would download.
    static func make(_ setup: PipelineSetup) throws -> PipelineDriving {
        ModelRegistry.customModelsDirectory = setup.modelsRoot
        TextEncoderModelDownloader.customModelsDirectory = setup.modelsRoot
        TextEncoderModelDownloader.reconfigureHubApi()
        let pipeline = Flux2Pipeline(model: model(setup.family), quantization: quantization(setup.quantization),
                                     vaeVariant: .standard, kleinEncoderPath: setup.textEncoderDirectory)
        guard pipeline.hasRequiredModels else { throw MLXEngineError.modelsMissing(variantID: setup.variantID) }
        return PackagePipeline(pipeline, setup: setup)
    }

    /// The package's model for a family. Klein 9B is the distilled one (4 steps), never the KV-cached or base model.
    static func model(_ family: ModelFamily) -> Flux2Model {
        switch family {
        case .klein4B: return .klein4B
        case .klein9B: return .klein9B
        }
    }

    /// The package's text encoder for a family: Qwen3-4B for Klein 4B, Qwen3-8B for Klein 9B.
    static func encoder(_ family: ModelFamily) -> KleinVariant {
        switch family {
        case .klein4B: return .klein4B
        case .klein9B: return .klein9B
        }
    }

    /// q4 quantizes the bf16 transformer to int4 at load. q8 loads Klein 4B's pre-quantized int8 checkpoint; Klein 9B
    /// has only bf16 weights, which the package quantizes to qint8 at load.
    static func quantization(_ quantization: Quantization) -> Flux2QuantizationConfig {
        switch quantization {
        case .q4: return Flux2QuantizationConfig(textEncoder: .mlx4bit, transformer: .int4)
        case .q8: return Flux2QuantizationConfig(textEncoder: .mlx8bit, transformer: .qint8)
        // fp16 and fp32 are Core ML models': the catalog refuses them on a FLUX variant, so they never reach this engine.
        case .bf16, .fp16, .fp32: return Flux2QuantizationConfig(textEncoder: .mlx8bit, transformer: .bf16)
        }
    }

    func textToImage(_ generation: Generation, progress: @escaping StepProgress) async throws -> CGImage {
        try await prepare(generation)
        return try await pipeline.generateTextToImage(prompt: generation.prompt, height: generation.height,
                                                      width: generation.width, steps: generation.steps,
                                                      guidance: Self.guidance, seed: generation.seed,
                                                      onProgress: stepCallback(generation, progress))
    }

    /// The spike's "Replace recipe": strength 1, no reference image, `compositeOnOriginal` so pixels outside the mask
    /// stay the original's, and a pixel budget of the whole input so nothing is scaled down.
    func inpaint(_ generation: Generation, image: CGImage, mask: CGImage,
                 progress: @escaping StepProgress) async throws -> CGImage {
        try await prepare(generation)
        let chain = Flux2MaskedInpaintingChain(
            pipeline: pipeline, prompt: generation.prompt, image: image, mask: mask, referenceImages: nil,
            useImageAsReference: false, steps: generation.steps, guidance: Self.guidance, seed: generation.seed,
            strength: 1.0,
            compositeOnOriginal: true, intent: .replace, maxPixels: image.width * image.height,
            onProgress: stepCallback(generation, progress))
        return try await chain.run().image
    }

    /// The Extend spike's recipe: the outpainting chain's call without its placement limits. The canvas (source over
    /// grey noise) is the image, the source the I2I reference, strength 1, `compositeOnOriginal`, and a pixel budget of
    /// the whole canvas so nothing is scaled. No `upsamplePrompt`, no VLM.
    func extend(_ generation: Generation, canvas: CGImage, mask: CGImage, reference: CGImage,
                progress: @escaping StepProgress) async throws -> CGImage {
        try await prepare(generation)
        let chain = Flux2MaskedInpaintingChain(
            pipeline: pipeline, prompt: generation.prompt, image: canvas, mask: mask, referenceImages: [reference],
            useImageAsReference: false, steps: generation.steps, guidance: Self.guidance, seed: generation.seed,
            strength: 1.0,
            compositeOnOriginal: true, intent: .replace, maxPixels: canvas.width * canvas.height,
            onProgress: stepCallback(generation, progress))
        return try await chain.run().image
    }

    func instruct(_ generation: Generation, image: CGImage, progress: @escaping StepProgress) async throws -> CGImage {
        try await prepare(generation)
        return try await pipeline.generateImageToImage(prompt: generation.prompt, images: [image],
                                                       height: generation.height, width: generation.width,
                                                       steps: generation.steps, guidance: Self.guidance,
                                                       seed: generation.seed,
                                                       maxReferencePixels: generation.width * generation.height,
                                                       onProgress: stepCallback(generation, progress))
    }

    /// Reference images (spike "How the package handles references"): the package's image-to-image call with 1–3
    /// images and no mask; each reference above `maxReferencePixels` is scaled down by the package, aspect kept.
    func reference(_ generation: Generation, images: [CGImage], maxReferencePixels: Int,
                   progress: @escaping StepProgress) async throws -> CGImage {
        try await prepare(generation)
        return try await pipeline.generateImageToImage(prompt: generation.prompt, images: images,
                                                       height: generation.height, width: generation.width,
                                                       steps: generation.steps, guidance: Self.guidance,
                                                       seed: generation.seed, maxReferencePixels: maxReferencePixels,
                                                       onProgress: stepCallback(generation, progress))
    }

    /// The spike's Improve call shape: the installed Qwen3 alone (no transformer, no VAE), our own system prompt,
    /// streaming. Never the package's `upsamplePrompt`, whose system prompt adds lettering to images. `chatQwen3`
    /// blocks its thread for seconds, so it runs on a dispatch queue, not on the Swift concurrency pool.
    func improve(_ improvement: Improvement, onChunk: @escaping @Sendable (String) -> Bool) async throws -> String {
        let encoders = FluxTextEncoders.shared
        cacheLimitBeforeImprove.withLock { saved in
            if saved == nil { saved = Memory.cacheLimit }
        }
        try await encoders.loadKleinModel(variant: encoderVariant, from: textEncoderDirectory.path)
        let messages = [["role": "system", "content": improvement.systemPrompt],
                        ["role": "user", "content": improvement.prompt]]
        let parameters = GenerateParameters(maxTokens: improvement.maxTokens, temperature: 0.7, topP: 0.9,
                                            repetitionPenalty: 1.1, seed: improvement.seed)
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try encoders.chatQwen3(messages: messages, parameters: parameters, stream: true,
                                                        onToken: onChunk)
                    continuation.resume(returning: result.text)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Unloads the encoder Improve loaded and puts MLX's cache limit back. A generation also sets its own limits per
    /// phase, so this only keeps the time between jobs as it was.
    func unloadTextModel() async {
        FluxTextEncoders.shared.unloadKleinModel()
        if let saved = cacheLimitBeforeImprove.withLock({ saved in defer { saved = nil }; return saved }) {
            Memory.cacheLimit = saved
        }
    }

    /// Frees the models between generations, from `PipelineHost` once it holds the gate. A cancelled generation frees
    /// them itself, from its step callback (`stepCallback`); the host then calls this too, to await a full unload.
    func unload() async {
        await pipeline.clearAll()
    }

    /// MLX's live and cached GPU memory: what unloading would give back (the package frees both).
    var residentBytes: Int64 {
        Int64(Memory.activeMemory + Memory.cacheMemory)
    }

    /// Klein 4B and 9B are step-distilled: guidance 1.0.
    private static let guidance: Float = 1.0

    /// `loadModels()` downloads whatever is missing, so it is only called when everything is on disk.
    private func prepare(_ generation: Generation) async throws {
        guard pipeline.hasRequiredModels else { throw MLXEngineError.modelsMissing(variantID: variantID) }
        // Cancelled before the load: don't spend seconds loading models just to free them again.
        if generation.cancel.isRequested { throw CancellationError() }
        try await pipeline.loadModels()
        if generation.cancel.isRequested { throw CancellationError() }
    }

    /// How a cancel reaches the package, which has no cancel API and isn't safe to change from another task while it
    /// generates. The package calls `onProgress` synchronously inside its denoising loop, on the generation's own
    /// task, after each step. There, once cancel is requested, the models are unloaded while the loop waits in the
    /// callback; the loop then throws `generationCancelled` at the next step's `guard let transformer`. A cancel during
    /// model load or prompt encoding therefore stops after the first step. `clearAll()` is async (it hops to the main
    /// actor), so the callback blocks until it has finished: nothing else touches the pipeline meanwhile.
    ///
    /// The package's KV-cached 9B model (`klein9BKV`, not used) has no per-step callback guard like this one; the
    /// distilled Klein 9B the app runs goes through the same denoising loop as 4B.
    private func stepCallback(_ generation: Generation, _ progress: @escaping StepProgress) -> StepProgress {
        let pipeline = pipeline
        let cancel = generation.cancel
        return { step, total in
            progress(step, total)
            guard cancel.shouldUnload(afterStep: step, of: total) else { return }
            let done = DispatchSemaphore(value: 0)
            Task.detached(priority: .userInitiated) {
                await pipeline.clearAll()
                done.signal()
            }
            done.wait()
        }
    }
}
