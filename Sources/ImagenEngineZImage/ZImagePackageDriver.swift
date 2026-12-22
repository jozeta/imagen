import CoreGraphics
import Foundation
import MLX
import Tokenizers
import ZImage

/// Drives the vendored Z-Image core, set up as the Z-Image spike measured it
/// (docs/superpowers/specs/2026-12-22-z-image-spike.md): the bf16 transformer quantized at load as the variant says
/// (4-bit, 8-bit, or kept at bf16), the VAE in
/// fp32, the Qwen3-4B encoder in bf16, the tokenizer from the snapshot's own folder, the scheduler's shift from its
/// config. Turbo is step-distilled: no guidance and no negative prompt. The only file that calls `ZImage`.
final class ZImagePackageDriver: ZImageDriving, @unchecked Sendable { // `ZImageHost` calls it one run at a time
    private var generator: ZImageGenerator?

    /// Tensors a ComfyUI-converted checkpoint carries that the model never uses (Beyond Reality's `norm_final`); the
    /// load stays strict about every other name.
    static let unusedWeights: Set<String> = ["norm_final.weight"]

    func load(_ folders: ZImageFolders) async throws {
        let snapshot = folders.snapshot
        let transformer = try ZImageWeights.loadTransformer(snapshotPath: folders.transformer.path, dtype: .bfloat16,
                                                            ignoring: Self.unusedWeights)
        if let bits = folders.transformerBits { ZImageWeights.quantizeDiT(transformer, bits: bits) }
        let vae = try ZImageWeights.loadVAE(snapshotPath: snapshot.path, dtype: .float32)
        let encoder = try ZImageWeights.loadTextEncoder(snapshotPath: snapshot.path, dtype: .bfloat16)
        // Reads tokenizer.json and its configs from the folder; never the network.
        let tokenizer = try await AutoTokenizer.from(modelFolder: snapshot.appendingPathComponent("tokenizer"))
        // Base brings its own scheduler (shift 6); the realism fine-tune uses Turbo's.
        let ownScheduler = folders.transformer.appendingPathComponent("scheduler/scheduler_config.json")
        let scheduler = Self.schedulerConfig(FileManager.default.fileExists(atPath: ownScheduler.path)
                                             ? folders.transformer : snapshot)
        generator = ZImageGenerator(transformer: transformer, vae: vae,
                                    textEncoder: ZImageTextEncoder(encoder: encoder, tokenizer: tokenizer),
                                    schedulerShift: scheduler.shift, schedulerDynamic: scheduler.dynamic,
                                    transformerDtype: .bfloat16)
    }

    func generate(_ generation: ZImageGeneration, onStep: @escaping @Sendable (Int, Int) -> Void) async throws -> CGImage {
        guard let generator else { throw ZImageEngineError.modelsMissing(variantID: "zimage") }
        // The core stops between steps when the Task is cancelled and skips the decode (empty pixels).
        let output: (pixels: [UInt8], width: Int, height: Int)
        if let source = generation.source {
            guard let input = Self.tensor(source) else { throw ZImageEngineError.badPixels }
            output = generator.generateImg2Img(prompt: generation.prompt, negativePrompt: generation.negativePrompt,
                                               image: input, width: generation.width, height: generation.height,
                                               steps: generation.steps, guidanceScale: generation.guidance,
                                               strength: generation.strength, seed: generation.seed,
                                               onStep: { onStep($0, $1) })
        } else {
            output = generator.generate(prompt: generation.prompt, negativePrompt: generation.negativePrompt,
                                        width: generation.width, height: generation.height, steps: generation.steps,
                                        guidanceScale: generation.guidance, seed: generation.seed,
                                        onStep: { onStep($0, $1) })
        }
        try Task.checkCancellation()
        guard let image = Self.image(rgb: output.pixels, width: output.width, height: output.height) else {
            throw ZImageEngineError.badPixels
        }
        return image
    }

    func unload() async {
        generator = nil
        // Release MLX's retained buffer pool so the memory goes back to the system.
        Memory.clearCache()
    }

    var residentBytes: Int64 {
        Int64(Memory.activeMemory + Memory.cacheMemory)
    }

    /// The scheduler's shift (Turbo 3.0) and dynamic shifting, from `scheduler/scheduler_config.json`.
    static func schedulerConfig(_ snapshot: URL) -> (shift: Float, dynamic: Bool) {
        let url = snapshot.appendingPathComponent("scheduler/scheduler_config.json")
        guard let data = try? Data(contentsOf: url), let config = try? JSONDecoder().decode(SchedulerConfig.self, from: data) else {
            return (3.0, false)
        }
        return (config.shift ?? 3.0, config.useDynamicShifting ?? false)
    }

    /// An image → the core's image input: [1, 3, H, W] float32 in [-1, 1], drawn in sRGB (alpha over black).
    static func tensor(_ image: CGImage) -> MLXArray? {
        let (width, height) = (image.width, image.height)
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let pixels = MLXArray(rgba, [height, width, 4])[0..., 0..., ..<3].asType(.float32)
        return (pixels.transposed(2, 0, 1) / 127.5 - 1).expandedDimensions(axis: 0)
    }

    /// Interleaved RGB8 → an sRGB image with a skipped alpha byte; nil unless there are exactly width × height × 3 bytes.
    static func image(rgb: [UInt8], width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, rgb.count == width * height * 3,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var rgbx = [UInt8](repeating: 255, count: width * height * 4)
        for pixel in 0 ..< width * height {
            rgbx[pixel * 4] = rgb[pixel * 3]
            rgbx[pixel * 4 + 1] = rgb[pixel * 3 + 1]
            rgbx[pixel * 4 + 2] = rgb[pixel * 3 + 2]
        }
        guard let provider = CGDataProvider(data: Data(rgbx) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// The fields of a snapshot's `scheduler/scheduler_config.json` the driver reads.
private struct SchedulerConfig: Decodable {
    var shift: Float?
    var useDynamicShifting: Bool?

    enum CodingKeys: String, CodingKey {
        case shift
        case useDynamicShifting = "use_dynamic_shifting"
    }
}
