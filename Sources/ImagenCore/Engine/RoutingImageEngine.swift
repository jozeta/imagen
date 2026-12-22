import CoreGraphics
import Foundation

/// The job runner's one `ImageEngine` over the two image engines: each run goes to its variant's engine (Z-Image for
/// Adult styles, FLUX for everything else) and ✨ Improve to FLUX. Before either works it frees the other's kept model,
/// so the two never hold memory at once and `heldModel()` (FLUX's, else Z-Image's) is all the memory guard must know.
public struct RoutingImageEngine: ImageEngine {
    private let flux: ImageEngine
    private let zImage: ImageEngine

    public init(flux: ImageEngine, zImage: ImageEngine) {
        self.flux = flux
        self.zImage = zImage
    }

    public func run(_ request: EngineRequest, progress: @Sendable (Double) -> Void) async throws -> CGImage {
        let (engine, other) = request.variant.engine == .zImage ? (zImage, flux) : (flux, zImage)
        await other.releaseMemory()
        return try await engine.run(request, progress: progress)
    }

    public func improve(_ request: ImproveRequest, onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        await zImage.releaseMemory()
        return try await flux.improve(request, onText: onText)
    }

    public func releaseMemory() async {
        await flux.releaseMemory()
        await zImage.releaseMemory()
    }

    public func heldModel() async -> HeldModel? {
        if let held = await flux.heldModel() { return held }
        return await zImage.heldModel()
    }
}
