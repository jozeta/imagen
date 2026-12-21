import CoreGraphics
import Flux2Chains
import Flux2Core
import FluxTextEncoders
import Foundation
import ImagenCore

/// Generates images on this Mac's GPU with FLUX.2 Klein 4B through flux-2-swift-mlx.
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
}

/// Drives one `Flux2Pipeline`, set up as the engine spike's "How the app feeds the package" section says.
final class PackagePipeline: PipelineDriving {
    /// The package marks `Flux2Pipeline` `@unchecked Sendable`; `PipelineHost` runs one generation at a time on it.
    private let pipeline: Flux2Pipeline
    private let variantID: String

    private init(_ pipeline: Flux2Pipeline, variantID: String) {
        self.pipeline = pipeline
        self.variantID = variantID
    }

    /// Points the package at the models root, then builds the pipeline. Throws if the package would download.
    static func make(_ setup: PipelineSetup) throws -> PipelineDriving {
        ModelRegistry.customModelsDirectory = setup.modelsRoot
        TextEncoderModelDownloader.customModelsDirectory = setup.modelsRoot
        TextEncoderModelDownloader.reconfigureHubApi()
        let pipeline = Flux2Pipeline(model: .klein4B, quantization: quantization(setup.quantization),
                                     vaeVariant: .standard, kleinEncoderPath: setup.textEncoderDirectory)
        guard pipeline.hasRequiredModels else { throw MLXEngineError.modelsMissing(variantID: setup.variantID) }
        return PackagePipeline(pipeline, variantID: setup.variantID)
    }

    /// q4 quantizes the bf16 transformer to int4 at load; q8 loads the pre-quantized int8 checkpoint.
    static func quantization(_ quantization: Quantization) -> Flux2QuantizationConfig {
        switch quantization {
        case .q4: return Flux2QuantizationConfig(textEncoder: .mlx4bit, transformer: .int4)
        case .q8: return Flux2QuantizationConfig(textEncoder: .mlx8bit, transformer: .qint8)
        case .bf16: return Flux2QuantizationConfig(textEncoder: .mlx8bit, transformer: .bf16)
        }
    }

    func textToImage(_ generation: Generation, progress: @escaping StepProgress) async throws -> CGImage {
        try await prepare()
        return try await pipeline.generateTextToImage(prompt: generation.prompt, height: generation.height,
                                                      width: generation.width, steps: generation.steps,
                                                      guidance: Self.guidance, seed: generation.seed, onProgress: progress)
    }

    /// The spike's "Replace recipe": strength 1, no reference image, `compositeOnOriginal` so pixels outside the mask
    /// stay the original's, and a pixel budget of the whole input so nothing is scaled down.
    func inpaint(_ generation: Generation, image: CGImage, mask: CGImage,
                 progress: @escaping StepProgress) async throws -> CGImage {
        try await prepare()
        let chain = Flux2MaskedInpaintingChain(
            pipeline: pipeline, prompt: generation.prompt, image: image, mask: mask, referenceImages: nil,
            useImageAsReference: false, steps: generation.steps, guidance: Self.guidance, seed: generation.seed,
            strength: 1.0,
            compositeOnOriginal: true, intent: .replace, maxPixels: image.width * image.height, onProgress: progress)
        return try await chain.run().image
    }

    func instruct(_ generation: Generation, image: CGImage, progress: @escaping StepProgress) async throws -> CGImage {
        try await prepare()
        return try await pipeline.generateImageToImage(prompt: generation.prompt, images: [image],
                                                       height: generation.height, width: generation.width,
                                                       steps: generation.steps, guidance: Self.guidance,
                                                       seed: generation.seed,
                                                       maxReferencePixels: generation.width * generation.height,
                                                       onProgress: progress)
    }

    func unload() async {
        await pipeline.clearAll()
    }

    /// Klein 4B is step-distilled: guidance 1.0.
    private static let guidance: Float = 1.0

    /// `loadModels()` downloads whatever is missing, so it is only called when everything is on disk.
    private func prepare() async throws {
        guard pipeline.hasRequiredModels else { throw MLXEngineError.modelsMissing(variantID: variantID) }
        try await pipeline.loadModels()
    }
}
