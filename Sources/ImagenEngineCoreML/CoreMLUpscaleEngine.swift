import CoreGraphics
import CoreML
import Foundation
import ImagenCore
import os

/// Loads a compiled model for a set of compute units (a `CoreMLTileModel`; a fake in tests).
typealias TileModelLoader = @Sendable (URL, MLComputeUnits) throws -> TileModel

/// Upscales images with Real-ESRGAN on the Neural Engine through Core ML, tile by tile (`TileUpscaler`).
///
/// Use one instance app-wide. The upscaler's component must be installed (`ModelStore.isInstalled`); its compiled
/// form is cached beside it (`CompiledModelCache`). Core ML only ever gets these local URLs.
public struct CoreMLUpscaleEngine: UpscaleEngine {
    private let host: UpscaleHost

    public init(catalog: ModelCatalog = .bundled) {
        self.init(catalog: catalog, compile: { try await MLModel.compileModel(at: $0) },
                  loader: { try CoreMLTileModel(compiledURL: $0, computeUnits: $1) })
    }

    init(catalog: ModelCatalog, compile: @escaping CompiledModelCache.Compile, loader: @escaping TileModelLoader) {
        host = UpscaleHost(catalog: catalog, compile: compile, loader: loader)
    }

    public func upscale(_ request: UpscaleRequest, progress: @escaping @Sendable (Double) -> Void) async throws
        -> CGImage {
        try await host.upscale(request, progress: progress)
    }

    public func releaseMemory() async {
        await host.releaseMemory()
    }
}

/// Keeps one loaded model between jobs and runs one upscale at a time, in the order they arrive.
actor UpscaleHost {
    private let catalog: ModelCatalog
    private let compile: CompiledModelCache.Compile
    private let loader: TileModelLoader
    private var loaded: (key: String, model: FallbackTileModel)?
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(catalog: ModelCatalog, compile: @escaping CompiledModelCache.Compile, loader: @escaping TileModelLoader) {
        self.catalog = catalog
        self.compile = compile
        self.loader = loader
    }

    func upscale(_ request: UpscaleRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage {
        let variant = request.variant, store = ModelStore(root: request.modelDirectory)
        guard store.isInstalled(variant, in: catalog),
              let component = catalog.components(of: variant).first(where: { $0.role == .upscaler }),
              let sourceFolder = component.files.lazy.compactMap(\.unpackTopFolder).first else {
            throw CoreMLEngineError.modelMissing(variantID: variant.id)
        }
        await acquire()
        defer { release() }
        // Cancelled while waiting for another job: nothing has been loaded for it.
        try Task.checkCancellation()

        let model = try await model(for: variant, store: store, component: component, sourceFolder: sourceFolder)
        let cancel = OSAllocatedUnfairLock(initialState: false)
        let (image, factor) = (request.image, request.factor)
        return try await withTaskCancellationHandler {
            // Seconds of synchronous tiles: on a thread of their own, not the concurrency pool.
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try TileUpscaler.run(image, factor: factor, model: model,
                                             isCancelled: { cancel.withLock { $0 } }, progress: progress)
                    })
                }
            }
        } onCancel: {
            cancel.withLock { $0 = true }
        }
    }

    func releaseMemory() async {
        await acquire()
        defer { release() }
        loaded = nil
    }

    /// The loaded model for this variant and models folder, or a fresh load of its compiled form on the Neural Engine.
    private func model(for variant: ModelVariant, store: ModelStore, component: ModelComponent,
                       sourceFolder: String) async throws -> FallbackTileModel {
        let key = "\(variant.id)\n\(store.root.standardizedFileURL.path)"
        if let loaded, loaded.key == key { return loaded.model }
        loaded = nil
        let cache = CompiledModelCache(store: store, component: component, sourceFolder: sourceFolder, compile: compile)
        let compiled: CompiledModel
        do {
            compiled = try await cache.compiledModel()
        } catch CompiledModelError.sourceNotInstalled {
            throw CoreMLEngineError.modelMissing(variantID: variant.id)
        }
        // An uncached compile is deleted when the model is dropped (released, replaced, or failing to load), not right
        // after loading: the CPU fallback loads it again.
        let model = try FallbackTileModel(url: compiled.url, loader: loader, ownsURL: compiled.isTemporary)
        loaded = (key, model)
        return model
    }

    private func acquire() async {
        if busy {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            busy = true
        }
    }

    /// Hands the gate to the next waiting job, if any (it stays busy), else opens it.
    private func release() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// A model loaded for the Neural Engine that, the first time a prediction there fails, loads again for the CPU alone,
/// retries that tile and keeps the CPU from then on. Used by one job at a time (`UpscaleHost`'s gate).
final class FallbackTileModel: TileModel, @unchecked Sendable {
    private let url: URL
    private let loader: TileModelLoader
    private var current: TileModel
    private var onCPU = false
    /// The compiled folder is a one-time compile this model deletes when it goes.
    private let ownsURL: Bool

    init(url: URL, loader: @escaping TileModelLoader, ownsURL: Bool = false) throws {
        self.url = url
        self.loader = loader
        self.ownsURL = ownsURL
        do {
            current = try loader(url, .cpuAndNeuralEngine)
        } catch {
            if ownsURL { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    deinit {
        if ownsURL { try? FileManager.default.removeItem(at: url) }
    }

    var tileSide: Int { current.tileSide }
    var scale: Int { current.scale }

    func upscale(_ planar: [Float]) throws -> [Float] {
        do {
            return try current.upscale(planar)
        } catch {
            guard !onCPU else { throw error }
            // On the CPU from now on only once that load worked; a failed one is tried again at the next failure.
            current = try loader(url, .cpuOnly)
            onCPU = true
            return try current.upscale(planar)
        }
    }
}
