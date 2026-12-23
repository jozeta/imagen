import CoreGraphics
import Darwin
import Foundation
import ImagenCore

/// Owns the loaded Z-Image model, as `PipelineHost` does for FLUX: one run at a time in arrival order, the model kept
/// loaded between runs of the same variant and models folder, every catalog file checked as installed and the folder
/// holding nothing else before a driver is made, and a full unload after a cancel or a failure.
actor ZImageHost {
    private let catalog: ModelCatalog
    private let factory: @Sendable () -> ZImageDriving
    private var loaded: Loaded?
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(catalog: ModelCatalog, factory: @escaping @Sendable () -> ZImageDriving) {
        self.catalog = catalog
        self.factory = factory
    }

    /// Uncensored Replace: how far the crop is renoised. It keeps the crop's light and framing and still changes what
    /// is there (the job blends only the masked part back).
    static let replaceStrength: Float = 0.8

    func run(_ request: EngineRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage {
        try Self.validate(request)
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        // Checked once this run holds the gate, right before anything may load.
        let folders = try folders(for: request.variant, root: request.modelDirectory)
        let driver = try await driver(for: request.variant.id, root: request.modelDirectory, folders: folders)
        let image: CGImage
        do {
            let guidance = Float(request.variant.guidance ?? 0)
            var generation = ZImageGeneration(prompt: request.prompt, width: request.width, height: request.height,
                                              steps: request.steps, seed: request.seed, guidance: guidance,
                                              negativePrompt: guidance > 1 ? Self.negative(request.avoid) : nil)
            if case let .inpaint(crop, _) = request.input {
                generation.source = crop
                generation.strength = Self.replaceStrength
            }
            image = try await driver.generate(generation) { step, total in
                progress(total > 0 ? min(1, Double(step) / Double(total)) : 0)
            }
            try Task.checkCancellation()
        } catch {
            // Cancelled or failed mid-run: unload while still holding the gate, so the next run loads fresh.
            await unloadCurrent()
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
        guard image.width == request.width, image.height == request.height else {
            throw ZImageEngineError.unexpectedOutputSize(width: image.width, height: image.height)
        }
        return image
    }

    /// The loaded variant, its models folder and the memory it holds; nil when none is. Waits for a run in progress.
    func heldModel() async -> HeldModel? {
        await acquire()
        defer { release() }
        return loaded.map { HeldModel(variantID: $0.variantID, modelsRoot: $0.root, bytes: $0.driver.residentBytes) }
    }

    /// Unloads the loaded model, if any, once the run in progress has finished.
    func releaseMemory() async {
        await acquire()
        defer { release() }
        await unloadCurrent()
    }

    private func unloadCurrent() async {
        guard let previous = loaded else { return }
        loaded = nil
        await previous.driver.unload()
    }

    private func driver(for variantID: String, root: URL, folders: ZImageFolders) async throws -> ZImageDriving {
        if let loaded, loaded.variantID == variantID,
           loaded.root.standardizedFileURL.path == root.standardizedFileURL.path {
            return loaded.driver
        }
        await unloadCurrent()
        let driver = factory()
        do {
            try await driver.load(folders)
        } catch {
            await driver.unload()
            throw error
        }
        loaded = Loaded(variantID: variantID, root: root, driver: driver)
        return driver
    }

    /// Every file installed and checked (`ModelStore.isInstalled`), and the folder holding only the catalog's files and
    /// imagen's own (`ModelFolderCheck`): the core loads every shard it finds in a folder.
    private func folders(for variant: ModelVariant, root: URL) throws -> ZImageFolders {
        let store = ModelStore(root: root)
        let components = catalog.components(of: variant)
        let has = { (component: ModelComponent, folder: String) in
            component.files.contains { $0.installRelativePath.hasPrefix(folder + "/") }
        }
        // A variant lists Turbo's whole snapshot first; a model's own transformer is the last component with one.
        guard store.isInstalled(variant, in: catalog),
              let snapshot = components.first,
              let transformer = components.last(where: { has($0, "transformer") }) else {
            throw ZImageEngineError.modelsMissing(variantID: variant.id)
        }
        for component in catalog.components(of: variant) {
            let directory = store.directory(for: component)
            if let name = ModelFolderCheck.unexpectedEntry(in: directory, component: component)
                ?? Self.appleDoubleWeights(in: directory) {
                throw ZImageEngineError.unexpectedFile(variantID: variant.id, name: name)
            }
        }
        return ZImageFolders(snapshot: store.directory(for: snapshot), transformer: store.directory(for: transformer),
                             transformerBits: Self.bits(variant.quantization))
    }

    /// The fixed negative prompt, then the user's Avoid choices in their order.
    static func negative(_ avoid: [AvoidChoice]) -> String {
        ([negativePrompt] + avoid.map(\.phrase)).joined(separator: ", ")
    }

    /// What a model with guidance (Base) is always steered away from; never shown.
    static let negativePrompt = "low quality, worst quality, blurry, out of focus, jpeg artifacts, deformed hands, "
        + "extra fingers, missing fingers, deformed face, distorted anatomy, extra limbs, watermark, text, signature"

    /// How a variant's quantization loads the bf16 transformer: 4 or 8 bits, or nil to keep it at bf16.
    static func bits(_ quantization: Quantization) -> Int? {
        switch quantization {
        case .q4: return 4
        case .q8: return 8
        case .bf16, .fp16, .fp32: return nil
        }
    }

    /// An AppleDouble `._*.safetensors` anywhere under `directory` (its path from there): the shared check lets `._*`
    /// through, and a loader that lists folders below Foundation (which hides `._*` names) would read one as weights.
    /// Listed with `readdir`, so the check sees what the disk holds; links are not followed.
    static func appleDoubleWeights(in directory: URL, prefix: String = "", depth: Int = 0) -> String? {
        guard depth < 8, let stream = opendir(directory.path) else { return nil }
        defer { closedir(stream) }
        while let entry = readdir(stream) {
            let bytes = withUnsafeBytes(of: entry.pointee.d_name) { Array($0.prefix { $0 != 0 }) }
            // A name that isn't UTF-8 can't be a catalog file; the shared check refuses it.
            guard let name = String(bytes: bytes, encoding: .utf8), name != ".", name != ".." else { continue }
            if name.hasPrefix("._"), name.lowercased().hasSuffix(".safetensors") { return prefix + name }
            let child = directory.appendingPathComponent(name, isDirectory: true)
            if Self.isFolder(type: Int32(entry.pointee.d_type), at: child),
               let found = appleDoubleWeights(in: child,
                                              prefix: prefix + name + "/", depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    /// A real folder (never a link): `readdir`'s type, or `lstat` where the volume reports none (SMB, NFS, FUSE).
    static func isFolder(type: Int32, at url: URL) -> Bool {
        if type != DT_UNKNOWN { return type == DT_DIR }
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    private static func validate(_ request: EngineRequest) throws {
        guard request.variant.engine == .zImage else { throw ZImageEngineError.unsupported }
        switch request.input {
        case .text: break
        case let .inpaint(crop, _) where crop.width == request.width && crop.height == request.height: break
        default: throw ZImageEngineError.unsupported
        }
        let (width, height) = (request.width, request.height)
        guard width > 0, height > 0, width % 16 == 0, height % 16 == 0 else {
            throw ZImageEngineError.invalidSize(width: width, height: height)
        }
    }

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

/// The model a host keeps between runs: which variant, from which models folder.
private struct Loaded {
    var variantID: String
    var root: URL
    var driver: ZImageDriving
}
