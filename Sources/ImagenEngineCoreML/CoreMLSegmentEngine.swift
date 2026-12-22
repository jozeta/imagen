import CoreGraphics
import CoreML
import Foundation
import ImagenCore

/// Click-to-select with SAM 2.1 on the Neural Engine through Core ML.
///
/// Use one instance app-wide. SAM's component must be installed (`ModelStore.isInstalled`); each of its three packages
/// is compiled and cached beside it (`CompiledModelCache`). Core ML only ever gets these local URLs.
public struct CoreMLSegmentEngine: SegmentEngine {
    private let host: SegmentHost

    public init(catalog: ModelCatalog = .bundled) {
        self.init(catalog: catalog, compile: { try await MLModel.compileModel(at: $0) },
                  loader: { try CoreMLSAMModels(packages: $0, units: $1) })
    }

    init(catalog: ModelCatalog, compile: @escaping CompiledModelCache.Compile, loader: @escaping SAMLoader) {
        host = SegmentHost(catalog: catalog, compile: compile, loader: loader)
    }

    public func prepare(_ image: SegmentImage) async throws {
        try await host.prepare(image)
    }

    public func segment(_ request: SegmentRequest) async throws -> RegionMask? {
        try await host.segment(request)
    }

    public func releaseMemory() async {
        await host.releaseMemory()
    }

    public func waitUntilIdle() async {
        await host.waitUntilIdle()
    }
}
