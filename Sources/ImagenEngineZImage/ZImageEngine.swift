import CoreGraphics
import Foundation
import ImagenCore

/// Makes images from text with Z-Image Turbo (Adult styles) on this Mac's GPU, through the vendored Z-Image core.
///
/// Use one instance app-wide, behind `RoutingImageEngine`: the instance keeps the model loaded between runs. Every file
/// of the variant must be installed before a run; nothing here downloads.
public struct ZImageEngine: ImageEngine {
    private let host: ZImageHost

    public init(catalog: ModelCatalog = .bundled) {
        host = ZImageHost(catalog: catalog, factory: { ZImagePackageDriver() })
    }

    public func run(_ request: EngineRequest, progress: @Sendable (Double) -> Void) async throws -> CGImage {
        try await withoutActuallyEscaping(progress) { progress in
            try await host.run(request, progress: progress)
        }
    }

    /// Z-Image has no ✨ Improve: Adult styles grey it out.
    public func improve(_ request: ImproveRequest, onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        throw ZImageEngineError.unsupported
    }

    public func releaseMemory() async {
        await host.releaseMemory()
    }

    public func heldModel() async -> HeldModel? {
        await host.heldModel()
    }
}
