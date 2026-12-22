import CoreGraphics
import CoreML
import Foundation
import ImagenCore

/// A fill model at its own square side: the image drawn at side × side and the mask as side × side bytes (255 = fill).
protocol FillModel: AnyObject, Sendable {
    var side: Int { get }
    func fill(image: CGImage, mask: [UInt8]) throws -> CGImage
}

/// Loads a compiled fill model for a set of compute units (a `CoreMLLaMaModel`; a fake in tests).
typealias FillModelLoader = @Sendable (URL, MLComputeUnits) throws -> FillModel

/// Fills Remove's area with LaMa through Core ML (`.all`, as the conversion was verified; the CPU alone once if a
/// prediction there fails). Use one instance app-wide; the model's component must be installed, and its compiled form
/// is cached beside it (`CompiledModelCache`). Core ML only ever gets these local URLs.
public struct CoreMLInpaintEngine: InpaintEngine {
    private let host: InpaintHost

    public init(catalog: ModelCatalog = .bundled) {
        self.init(catalog: catalog, compile: { try await MLModel.compileModel(at: $0) },
                  loader: { try CoreMLLaMaModel(compiledURL: $0, computeUnits: $1) })
    }

    init(catalog: ModelCatalog, compile: @escaping CompiledModelCache.Compile, loader: @escaping FillModelLoader) {
        host = InpaintHost(catalog: catalog, compile: compile, loader: loader)
    }

    public func inpaint(_ request: InpaintRequest) async throws -> CGImage {
        try await host.inpaint(request)
    }

    public func releaseMemory() async {
        await host.releaseMemory()
    }
}

/// Keeps one loaded model between fills. An actor: fills run one at a time (each well under a second).
actor InpaintHost {
    private let catalog: ModelCatalog
    private let compile: CompiledModelCache.Compile
    private let loader: FillModelLoader
    private var loaded: (key: String, model: FallbackFillModel)?

    init(catalog: ModelCatalog, compile: @escaping CompiledModelCache.Compile, loader: @escaping FillModelLoader) {
        self.catalog = catalog
        self.compile = compile
        self.loader = loader
    }

    func inpaint(_ request: InpaintRequest) async throws -> CGImage {
        let width = request.image.width, height = request.image.height
        guard request.mask.width == width, request.mask.height == height else {
            throw CoreMLEngineError.unexpectedModel("mask size")
        }
        let model = try await model(for: request.variant, store: ModelStore(root: request.modelDirectory))
        try Task.checkCancellation()
        let side = model.side
        guard let image = FillPixels.drawn(request.image, side: side),
              let mask = FillPixels.binaryMask(request.mask, side: side) else {
            throw CoreMLEngineError.unexpectedModel("input")
        }
        let filled = try model.fill(image: image, mask: mask)
        guard let result = FillPixels.drawn(filled, width: width, height: height) else {
            throw CoreMLEngineError.unexpectedModel("output")
        }
        try Task.checkCancellation()
        return result
    }

    func releaseMemory() {
        loaded = nil
    }

    private func model(for variant: ModelVariant, store: ModelStore) async throws -> FallbackFillModel {
        let key = "\(variant.id)\n\(store.root.standardizedFileURL.path)"
        if let loaded, loaded.key == key { return loaded.model }
        loaded = nil
        guard store.isInstalled(variant, in: catalog),
              let component = catalog.components(of: variant).first(where: { $0.role == .inpainter }),
              let folder = component.files.lazy.compactMap({ file -> String? in
                  guard let top = file.path.split(separator: "/").first, top.hasSuffix(".mlpackage") else { return nil }
                  return String(top)
              }).first else {
            throw CoreMLEngineError.modelMissing(variantID: variant.id)
        }
        let cache = CompiledModelCache(store: store, component: component, sourceFolder: folder, compile: compile)
        let compiled: CompiledModel
        do {
            compiled = try await cache.compiledModel()
        } catch CompiledModelError.sourceNotInstalled {
            throw CoreMLEngineError.modelMissing(variantID: variant.id)
        }
        let model = try FallbackFillModel(url: compiled.url, loader: loader, ownsURL: compiled.isTemporary)
        loaded = (key, model)
        return model
    }
}

/// Loaded for every compute unit; the first time a fill there fails, loads again for the CPU alone, retries and keeps
/// the CPU. Used by one fill at a time (`InpaintHost` is an actor).
final class FallbackFillModel: @unchecked Sendable {
    private let url: URL
    private let loader: FillModelLoader
    private var current: FillModel
    private var onCPU = false
    private let ownsURL: Bool

    init(url: URL, loader: @escaping FillModelLoader, ownsURL: Bool) throws {
        self.url = url
        self.loader = loader
        self.ownsURL = ownsURL
        do {
            current = try loader(url, .all)
        } catch {
            if ownsURL { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    deinit {
        if ownsURL { try? FileManager.default.removeItem(at: url) }
    }

    var side: Int { current.side }

    func fill(image: CGImage, mask: [UInt8]) throws -> CGImage {
        do {
            return try current.fill(image: image, mask: mask)
        } catch {
            guard !onCPU else { throw error }
            current = try loader(url, .cpuOnly)
            onCPU = true
            return try current.fill(image: image, mask: mask)
        }
    }
}

/// Drawing to and from the model's square.
enum FillPixels {
    static func drawn(_ image: CGImage, side: Int) -> CGImage? {
        drawn(image, width: side, height: side)
    }

    /// The image redrawn at a size (sRGB, premultiplied RGBA, high-quality scaling).
    static func drawn(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// The mask at side × side, rows top to bottom: 255 wherever any of it is set, else 0.
    static func binaryMask(_ mask: CGImage, side: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: side * side)
        let drew: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(mask, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drew ? bytes.map { $0 > 0 ? 255 : 0 } : nil
    }
}
