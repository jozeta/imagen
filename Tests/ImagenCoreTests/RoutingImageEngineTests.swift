import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// One `ImageEngine` for the job runner over FLUX and Z-Image: each run goes to its variant's engine, and only one of
/// the two holds a model at a time.
final class RoutingImageEngineTests: XCTestCase {
    static let root = URL(fileURLWithPath: "/nonexistent/models")

    static func variant(_ id: String, engine: ModelEngine) -> ModelVariant {
        ModelVariant(id: id, displayName: id, quantization: .q4, licence: "Apache-2.0",
                     licenceURL: URL(string: "https://example.invalid/licence")!, componentIDs: ["c"], peaks: [],
                     defaultSteps: 4, tasks: [.create], engine: engine, adult: engine == .zImage ? true : nil)
    }

    static func request(_ engine: ModelEngine) -> EngineRequest {
        EngineRequest(variant: variant(engine == .zImage ? "z" : "f", engine: engine), modelDirectory: root, input: .text,
                      prompt: "a", width: 16, height: 16, steps: 4, seed: 1)
    }

    func testRoutesByEngine() async throws {
        let flux = FakeEngine()
        let zImage = FakeEngine()
        let routing = RoutingImageEngine(flux: flux, zImage: zImage)

        _ = try await routing.run(Self.request(.zImage), progress: { _ in })
        _ = try await routing.run(Self.request(.flux2), progress: { _ in })

        let fluxIDs = await flux.requests.map(\.variant.id)
        let zImageIDs = await zImage.requests.map(\.variant.id)
        XCTAssertEqual(fluxIDs, ["f"])
        XCTAssertEqual(zImageIDs, ["z"])
    }

    func testARunFreesTheOtherEnginesModelFirst() async throws {
        let flux = FakeEngine(held: "f", heldRoot: Self.root)
        let zImage = FakeEngine()
        let routing = RoutingImageEngine(flux: flux, zImage: zImage)

        _ = try await routing.run(Self.request(.zImage), progress: { _ in })
        let fluxReleases = await flux.releases
        XCTAssertEqual(fluxReleases, 1)

        _ = try await routing.run(Self.request(.flux2), progress: { _ in })
        let zImageReleases = await zImage.releases
        XCTAssertEqual(zImageReleases, 1)
    }

    func testImproveGoesToFluxAfterFreeingZImage() async throws {
        let flux = FakeEngine()
        let zImage = FakeEngine(held: "z", heldRoot: Self.root)
        let routing = RoutingImageEngine(flux: flux, zImage: zImage)
        let request = ImproveRequest(variant: Self.variant("f", engine: .flux2), modelDirectory: Self.root,
                                     systemPrompt: "s", prompt: "p", maxTokens: 10, seed: 1)

        _ = try await routing.improve(request) { _ in true }

        let improves = await flux.improveRequests.count
        let zImageReleases = await zImage.releases
        XCTAssertEqual(improves, 1)
        XCTAssertEqual(zImageReleases, 1)
    }

    func testReleaseMemoryFreesBoth() async {
        let flux = FakeEngine()
        let zImage = FakeEngine()
        await RoutingImageEngine(flux: flux, zImage: zImage).releaseMemory()
        let releases = [await flux.releases, await zImage.releases]
        XCTAssertEqual(releases, [1, 1])
    }

    func testHeldModelIsWhicheverHoldsOne() async {
        let none = await RoutingImageEngine(flux: FakeEngine(), zImage: FakeEngine()).heldModel()
        XCTAssertNil(none)
        let zImage = await RoutingImageEngine(flux: FakeEngine(), zImage: FakeEngine(held: "z", heldRoot: Self.root))
            .heldModel()
        XCTAssertEqual(zImage?.variantID, "z")
        let flux = await RoutingImageEngine(flux: FakeEngine(held: "f", heldRoot: Self.root),
                                            zImage: FakeEngine(held: "z", heldRoot: Self.root)).heldModel()
        XCTAssertEqual(flux?.variantID, "f", "FLUX first")
    }
}
