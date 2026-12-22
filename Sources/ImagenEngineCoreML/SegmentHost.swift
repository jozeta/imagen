import CoreGraphics
import CoreML
import Foundation
import ImagenCore

/// Keeps SAM's models and the latest image's encoding between clicks, and runs one call at a time, in the order they
/// arrive (the upscaler host's gate).
actor SegmentHost {
    private let catalog: ModelCatalog
    private let compile: CompiledModelCache.Compile
    private let loader: SAMLoader
    private var loaded: (key: String, models: FallbackSAMModels)?
    private var encoded: (key: UUID, embedding: SAMEmbedding)?
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// The package-name parts that pick each model's package out of the component's top folders.
    static let packageNames: [(SAMPart, String)] = [(.encoder, "ImageEncoder"), (.prompt, "PromptEncoder"),
                                                    (.decoder, "MaskDecoder")]

    init(catalog: ModelCatalog, compile: @escaping CompiledModelCache.Compile, loader: @escaping SAMLoader) {
        self.catalog = catalog
        self.compile = compile
        self.loader = loader
    }

    func prepare(_ image: SegmentImage) async throws {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        _ = try await embedding(for: image)
    }

    func segment(_ request: SegmentRequest) async throws -> RegionMask? {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        let (models, embedding) = try await embedding(for: request.image)
        // Cancelled while encoding: the encoding is kept for the next click, the decode doesn't run.
        try Task.checkCancellation()
        let size = CGSize(width: request.image.image.width, height: request.image.image.height)
        let promptPoint = SegmentGeometry.promptPoint(request.point, imageSize: size)
        let decoded = try await Self.offActor { try models.decode(embedding, promptPoint: promptPoint) }
        return RegionMask(point: request.point, imageSize: size, logits: decoded.logits, scores: decoded.scores)
    }

    func releaseMemory() async {
        await acquire()
        defer { release() }
        encoded = nil
        loaded = nil
    }

    /// Takes the gate and hands it on: every call ahead of this one has returned.
    func waitUntilIdle() async {
        await acquire()
        release()
    }

    /// The image's encoding (kept for its key), and the models it was made with.
    private func embedding(for image: SegmentImage) async throws -> (FallbackSAMModels, SAMEmbedding) {
        let models = try await models(for: image.variant, root: image.modelDirectory)
        if let encoded, encoded.key == image.key { return (models, encoded.embedding) }
        encoded = nil
        let source = image.image
        let embedding = try await Self.offActor { try models.encode(try EncoderInput.pixelBuffer(source)) }
        encoded = (image.key, embedding)
        return (models, embedding)
    }

    /// The loaded models for this variant and models folder, or a fresh load of their compiled forms on the Neural
    /// Engine. A new load drops the kept encoding (it belongs to the models it was made with).
    private func models(for variant: ModelVariant, root: URL) async throws -> FallbackSAMModels {
        let store = ModelStore(root: root)
        let key = "\(variant.id)\n\(store.root.standardizedFileURL.path)"
        if let loaded, loaded.key == key { return loaded.models }
        loaded = nil
        encoded = nil
        guard store.isInstalled(variant, in: catalog),
              let component = catalog.components(of: variant).first(where: { $0.role == .segmenter }) else {
            throw CoreMLEngineError.modelMissing(variantID: variant.id)
        }
        let folders = try Self.packageFolders(of: component)
        var compiled: [SAMPart: CompiledModel] = [:]
        var temporary: [URL] = []
        do {
            // One after another: three compiles at once would triple the compiler's memory.
            for (part, _) in Self.packageNames {
                guard let folder = folders[part] else { throw CoreMLEngineError.unexpectedModel("\(part)") }
                let cache = CompiledModelCache(store: store, component: component, sourceFolder: folder,
                                               compile: compile)
                let model = try await cache.compiledModel()
                compiled[part] = model
                if model.isTemporary { temporary.append(model.url) }
            }
        } catch CompiledModelError.sourceNotInstalled {
            Self.remove(temporary)
            throw CoreMLEngineError.modelMissing(variantID: variant.id)
        } catch {
            Self.remove(temporary)
            throw error
        }
        guard let encoder = compiled[.encoder]?.url, let prompt = compiled[.prompt]?.url,
              let decoder = compiled[.decoder]?.url else { throw CoreMLEngineError.unexpectedModel("packages") }
        let packages = SAMPackages(encoder: encoder, prompt: prompt, decoder: decoder)
        let models = try FallbackSAMModels(packages: packages, loader: loader, ownedURLs: temporary)
        loaded = (key, models)
        return models
    }

    /// Each model's package: exactly one of the component's top `.mlpackage` folders names it.
    static func packageFolders(of component: ModelComponent) throws -> [SAMPart: String] {
        let tops = Set(component.files.compactMap { file -> String? in
            guard let top = file.path.split(separator: "/").first, top.hasSuffix(".mlpackage") else { return nil }
            return String(top)
        })
        var folders: [SAMPart: String] = [:]
        for (part, name) in packageNames {
            let matches = tops.filter { $0.contains(name) }
            guard matches.count == 1, let folder = matches.first else {
                throw CoreMLEngineError.unexpectedModel("\(matches.count) \(name) packages")
            }
            folders[part] = folder
        }
        return folders
    }

    static func remove(_ urls: [URL]) {
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }

    /// Seconds of synchronous Core ML work: on a thread of its own, not the concurrency pool.
    private static func offActor<T>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(with: Result { try body() }) }
        }
    }

    private func acquire() async {
        if busy {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            busy = true
        }
    }

    /// Hands the gate to the next waiting call, if any (it stays busy), else opens it.
    private func release() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// SAM's models loaded for the Neural Engine. The first time one model's prediction fails there, that model alone is
/// loaded again for the CPU, the call is retried once and the model stays on the CPU. Used by one call at a time
/// (`SegmentHost`'s gate).
final class FallbackSAMModels: @unchecked Sendable {
    private let models: SAMModels
    private var units = SAMComputeUnits.neuralEngine
    /// One-time compiles (the models folder couldn't take the cache), deleted when the models go.
    private let ownedURLs: [URL]

    init(packages: SAMPackages, loader: SAMLoader, ownedURLs: [URL]) throws {
        self.ownedURLs = ownedURLs
        do {
            models = try loader(packages, units)
        } catch {
            SegmentHost.remove(ownedURLs)
            throw error
        }
    }

    deinit {
        SegmentHost.remove(ownedURLs)
    }

    func encode(_ pixels: CVPixelBuffer) throws -> SAMEmbedding {
        try withFallback { try models.encode(pixels) }
    }

    func decode(_ embedding: SAMEmbedding, promptPoint: CGPoint) throws -> SAMDecoded {
        try withFallback { try models.decode(embedding, promptPoint: promptPoint) }
    }

    /// Retries after each model that fails on the Neural Engine is moved to the CPU; a failure on the CPU is final.
    private func withFallback<T>(_ body: () throws -> T) throws -> T {
        while true {
            do {
                return try body()
            } catch let failure as SAMPredictionError {
                guard units[failure.part] != .cpuOnly else { throw failure.underlying }
                // On the CPU from now on only once that load worked; a failed one is tried again next time.
                try models.reload(failure.part, units: .cpuOnly)
                units[failure.part] = .cpuOnly
            }
        }
    }
}
