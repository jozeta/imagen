import CoreGraphics
import CoreImage
import Foundation
import ImagenCore

/// Owns the loaded pipeline: one at a time, reused while the same variant is asked for (loading takes seconds),
/// replaced when another variant is. Runs one generation at a time, in the order they arrive.
actor PipelineHost {
    private let catalog: ModelCatalog
    private let factory: PipelineFactory
    private var loaded: (setup: PipelineSetup, pipeline: PipelineDriving)?
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(catalog: ModelCatalog, factory: @escaping PipelineFactory) {
        self.catalog = catalog
        self.factory = factory
    }

    func run(_ request: EngineRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage {
        try Self.validate(request)
        await acquire()
        defer { release() }
        // Cancelled while waiting for another run: nothing has touched the loaded pipeline.
        try Task.checkCancellation()
        // Checked once this run holds the gate, right before the package may load files: not while it waited.
        let setup = try setup(for: request.variant, modelDirectory: request.modelDirectory)

        let pipeline = try await pipeline(for: setup)
        let steps: StepProgress = { step, total in progress(total > 0 ? min(1, Double(step) / Double(total)) : 0) }
        let cancel = CancelSignal()
        let image: CGImage
        do {
            image = try await withTaskCancellationHandler {
                try await Self.generate(request, on: pipeline, cancel: cancel, progress: steps)
            } onCancel: {
                // Only a flag: the pipeline unloads itself from its own step callback (see `PackagePipeline`).
                cancel.request()
            }
        } catch {
            // Cancelled or failed, the package may be half loaded (a failed run can keep its text encoder object while
            // Improve clears the shared encoder it points to): unload while still holding the gate, so the next job
            // builds a fresh pipeline and never overlaps an unload.
            loaded = nil
            await pipeline.unload()
            if cancel.isRequested || Task.isCancelled { throw CancellationError() }
            throw error
        }
        // Cancelled after the package returned: its models are intact, so the pipeline stays loaded.
        if cancel.isRequested || Task.isCancelled { throw CancellationError() }
        guard image.width == request.width, image.height == request.height else {
            throw MLXEngineError.unexpectedOutputSize(width: image.width, height: image.height)
        }
        return image
    }

    /// ✨ Improve prompt on the variant's text encoder, under the same gate as `run`: the package's text encoders are
    /// one process-wide object that a generation's own prompt encoding also loads and clears. The variant's pipeline
    /// is the one `run` would use (made, or swapped for the loaded one, without loading any image model); the encoder
    /// is unloaded again before the gate opens, whatever happened. A cancel only sets a flag, which stops the package
    /// at its next chunk (every 10 tokens); nothing reaches `onText` after it.
    func improve(_ request: ImproveRequest, onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        let setup = try setup(for: request.variant, modelDirectory: request.modelDirectory)

        let pipeline = try await pipeline(for: setup)
        let improvement = Improvement(systemPrompt: request.systemPrompt, prompt: request.prompt,
                                      maxTokens: request.maxTokens, seed: request.seed)
        let cancel = CancelSignal()
        let answer = StreamedAnswer()
        let raw: String
        do {
            raw = try await withTaskCancellationHandler {
                try await pipeline.improve(improvement) { chunk in
                    guard !cancel.isRequested else { return false }
                    guard let text = answer.append(chunk) else { return true }
                    if onText(text) { return true }
                    cancel.request()
                    return false
                }
            } onCancel: {
                cancel.request()
            }
        } catch {
            await pipeline.unloadTextModel()
            if cancel.isRequested || Task.isCancelled { throw CancellationError() }
            throw error
        }
        await pipeline.unloadTextModel()
        if cancel.isRequested || Task.isCancelled { throw CancellationError() }
        return PromptImprovement.cleaned(raw)
    }

    /// The variant whose pipeline is loaded, its models folder and the memory it holds; nil when none is. Waits for the
    /// run in progress (and a cancelled run's unload) to finish first, as `releaseMemory` does.
    func heldModel() async -> HeldModel? {
        await acquire()
        defer { release() }
        return loaded.map {
            HeldModel(variantID: $0.setup.variantID, modelsRoot: $0.setup.modelsRoot, bytes: $0.pipeline.residentBytes)
        }
    }

    /// Unloads the loaded pipeline, if any, once the run in progress (and a cancelled run's unload) has finished.
    func releaseMemory() async {
        await acquire()
        defer { release() }
        guard let previous = loaded else { return }
        loaded = nil
        await previous.pipeline.unload()
    }

    private static func generate(_ request: EngineRequest, on pipeline: PipelineDriving, cancel: CancelSignal,
                                 progress: @escaping StepProgress) async throws -> CGImage {
        let generation = Generation(prompt: request.prompt, width: request.width, height: request.height,
                                    steps: request.steps, seed: request.seed, cancel: cancel)
        switch request.input {
        case .text:
            return try await pipeline.textToImage(generation, progress: progress)
        case let .inpaint(image, mask):
            // The package's inpainting guide: a hard mask leaves a seam, feather it with σ ≈ width / 30.
            guard let soft = MaskFeather.feathered(mask, sigma: Double(request.width) / 30) else {
                throw MLXEngineError.maskUnusable
            }
            return try await pipeline.inpaint(generation, image: image, mask: soft, progress: progress)
        case let .instruct(image):
            return try await pipeline.instruct(generation, image: image, progress: progress)
        case let .reference(images):
            return try await pipeline.reference(generation, images: images, maxReferencePixels: ReferenceScaling.maxPixels,
                                                progress: progress)
        case let .extend(canvas, mask, reference):
            // The mask already carries Extend's ramp (`ExtendCanvas.mask`): no feathering on top.
            return try await pipeline.extend(generation, canvas: canvas, mask: mask, reference: reference,
                                             progress: progress)
        }
    }

    private func pipeline(for setup: PipelineSetup) async throws -> PipelineDriving {
        if let loaded, loaded.setup == setup { return loaded.pipeline }
        if let previous = loaded {
            loaded = nil
            await previous.pipeline.unload()
        }
        let pipeline = try factory(setup)
        loaded = (setup, pipeline)
        return pipeline
    }

    /// Checks every file of the variant is installed before the package is touched, so it never downloads:
    /// `ModelStore.isInstalled` holds only while each file's size and modification date still match the stamp written
    /// when its SHA-256 last matched (at download, or by `ModelCheck`). The hash itself isn't recomputed here.
    /// imagen's own files at the top of a FLUX model folder: the verified and failed markers (the unpack and compile
    /// entries belong to the Core ML models only).
    static let ownNames: Set<String> = [ModelStore.markerName, ModelStore.failedName]

    /// What `unexpectedEntry` makes of one entry: allowed as it is, refused, or a listed folder to look inside.
    enum EntryVerdict { case allowed, refused, folder }

    /// Files Finder and macOS write into any folder they show or index.
    static let macOSNames: Set<String> = [".DS_Store", ".localized", "Icon\r"]

    /// The first entry of a model folder that isn't the catalog's (a listed file or a folder on its path) or imagen's
    /// own (`ownNames`, a listed file's partial download), as a path relative to the folder; nil when none.
    /// The package picks files by what a folder holds, not by imagen's list: it merges every `flux-2-klein*` weights
    /// file, prefers a `model.safetensors` or `diffusion_pytorch_model.safetensors`, loads a `mlx-prequantized/` export
    /// in place of the weights and a `vae/` subfolder in place of the VAE. A listed file (or its partial download) must
    /// be a regular file and a folder on a listed path a real folder, never a link; an unreadable folder counts as
    /// unexpected. Files macOS writes itself (`macOSNames`, AppleDouble `._*`) are allowed as regular files at any
    /// level: the package reads files by exact name and leaves `._*` out of every weights listing.
    static func unexpectedEntry(in directory: URL, component: ModelComponent) -> String? {
        let listed = Set(component.installedFiles.map(\.installRelativePath))
        let files = listed.union(listed.map { $0 + ModelStore.partialSuffix })
        var folders = Set<String>()
        for path in listed {
            var parts = path.split(separator: "/").dropLast()
            while !parts.isEmpty {
                folders.insert(parts.joined(separator: "/"))
                parts = parts.dropLast()
            }
        }
        func verdict(_ name: String, path: String, type: mode_t, atTop: Bool) -> EntryVerdict {
            if atTop, Self.ownNames.contains(name) { return .allowed }
            if Self.macOSNames.contains(name) || name.hasPrefix("._") || files.contains(path) {
                return type == S_IFREG ? .allowed : .refused
            }
            guard folders.contains(path), type == S_IFDIR else { return .refused }
            return .folder
        }
        func walk(_ relative: String) -> String? {
            let url = relative.isEmpty ? directory : directory.appendingPathComponent(relative)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
                return relative.isEmpty ? "." : relative
            }
            for name in names.sorted() {
                let path = relative.isEmpty ? name : relative + "/" + name
                var info = stat()
                guard lstat(directory.appendingPathComponent(path).path, &info) == 0 else { return path }
                switch verdict(name, path: path, type: info.st_mode & S_IFMT, atTop: relative.isEmpty) {
                case .allowed: continue
                case .refused: return path
                case .folder: if let found = walk(path) { return found }
                }
            }
            return nil
        }
        return walk("")
    }

    private func setup(for variant: ModelVariant, modelDirectory: URL) throws -> PipelineSetup {
        let store = ModelStore(root: modelDirectory)
        guard store.isInstalled(variant, in: catalog) else {
            throw MLXEngineError.modelsMissing(variantID: variant.id)
        }
        for component in catalog.components(of: variant) {
            if let name = Self.unexpectedEntry(in: store.directory(for: component), component: component) {
                throw MLXEngineError.unexpectedFile(variantID: variant.id, name: name)
            }
        }
        guard let encoder = catalog.components(of: variant).first(where: { $0.role == .textEncoder }) else {
            throw MLXEngineError.noTextEncoder(variantID: variant.id)
        }
        return PipelineSetup(variantID: variant.id, family: variant.family, quantization: variant.quantization,
                             modelsRoot: store.root, textEncoderDirectory: store.directory(for: encoder))
    }

    private static func validate(_ request: EngineRequest) throws {
        let (width, height) = (request.width, request.height)
        guard width > 0, height > 0, width % 16 == 0, height % 16 == 0 else {
            throw MLXEngineError.invalidSize(width: width, height: height)
        }
        func matches(_ image: CGImage) -> Bool { image.width == width && image.height == height }
        switch request.input {
        case .text:
            break
        case let .inpaint(image, mask):
            guard matches(image), matches(mask) else { throw MLXEngineError.inputSizeMismatch }
        case let .instruct(image):
            guard matches(image) else { throw MLXEngineError.inputSizeMismatch }
        case let .reference(images):
            // The package's own limit, checked before any model loads.
            guard (1 ... ReferenceScaling.maxCount).contains(images.count) else {
                throw MLXEngineError.referenceCount(images.count)
            }
        case let .extend(canvas, mask, _):
            guard matches(canvas), matches(mask) else { throw MLXEngineError.inputSizeMismatch }
        }
    }

    /// Runs waiting for the one in progress (tests).
    var waitingCount: Int { waiting.count }

    private func acquire() async {
        guard busy else {
            busy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// The answer streamed so far: raw chunks in, the cleaned text out only when it changed and isn't empty.
final class StreamedAnswer: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var raw = ""
    private var shown = ""

    func append(_ chunk: String) -> String? {
        lock.withLock {
            raw += chunk
            let text = PromptImprovement.cleaned(raw)
            guard !text.isEmpty, text != shown else { return nil }
            shown = text
            return text
        }
    }
}

/// Softens a mask's edge with a Gaussian blur, keeping it an 8-bit grey image of the same size.
enum MaskFeather {
    /// Creating a CIContext is costly; one is reused (CIContext is thread-safe).
    private static let context = CIContext()

    static func feathered(_ mask: CGImage, sigma: Double) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: mask.width, height: mask.height)
        let blurred = CIImage(cgImage: mask).clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: bounds)
        guard let rendered = context.createCGImage(blurred, from: bounds),
              let grey = CGContext(data: nil, width: mask.width, height: mask.height, bitsPerComponent: 8,
                                   bytesPerRow: mask.width, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        grey.draw(rendered, in: bounds)
        return grey.makeImage()
    }
}
