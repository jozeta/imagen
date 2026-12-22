import Foundation
@testable import ImagenCore
import XCTest
@testable import ImagenEngineMLX

/// The variant's model family reaches the package: Klein 9B loads the 9B transformer and Qwen3-8B, and the 8-bit 9B
/// asks the package to quantize the bf16 transformer at load.
final class PipelineHostFamilyTests: XCTestCase {
    func testTheSetupCarriesTheVariantsFamily() async throws {
        let models = try EngineTestModels(self)
        var nineB = models.otherVariant
        nineB.declaredFamily = .klein9B
        let catalog = try ModelCatalog(components: models.catalog.components, variants: [models.variant, nineB])
        let factory = FakeFactory()
        let host = PipelineHost(catalog: catalog, factory: { try factory.make($0) })

        _ = try await host.run(models.request(.text), progress: { _ in })
        _ = try await host.run(models.request(.text, variant: nineB), progress: { _ in })

        XCTAssertEqual(factory.made.map(\.family), [.klein4B, .klein9B])
        XCTAssertEqual(factory.made.map(\.variantID), [models.variant.id, nineB.id], "a new family is a new pipeline")
    }

    func testThePackageModelFollowsTheFamily() {
        XCTAssertEqual(PackagePipeline.model(.klein4B).rawValue, "klein-4b")
        XCTAssertEqual(PackagePipeline.model(.klein9B).rawValue, "klein-9b")
        XCTAssertEqual(PackagePipeline.encoder(.klein4B).rawValue, "4b")
        XCTAssertEqual(PackagePipeline.encoder(.klein9B).rawValue, "9b")
    }

    /// q8 is `qint8` for both families: 4B loads its pre-quantized int8 checkpoint, 9B (bf16 only on Hugging Face) is
    /// quantized at load. Either way the 8-bit Qwen3 encoder.
    func testQuantizationIsTheSameForBothFamilies() {
        let q8 = PackagePipeline.quantization(.q8) // swiftlint:disable:this identifier_name
        XCTAssertEqual(q8.transformer.rawValue, "qint8")
        XCTAssertEqual(q8.textEncoder.rawValue, "8bit")
        XCTAssertEqual(PackagePipeline.quantization(.bf16).transformer.rawValue, "bf16")
    }
}

/// What the engine reports holding between runs: the loaded pipeline's variant, until released.
final class PipelineHostHeldModelTests: XCTestCase {
    func testHeldModelFollowsTheLoadedPipeline() async throws {
        let models = try EngineTestModels(self)
        let host = PipelineHost(catalog: models.catalog, factory: { [factory = FakeFactory()] in try factory.make($0) })
        let before = await host.heldModel()
        XCTAssertNil(before)

        _ = try await host.run(models.request(.text), progress: { _ in })
        let held = await host.heldModel()
        XCTAssertEqual(held, HeldModel(variantID: models.variant.id, modelsRoot: models.request(.text).modelDirectory,
                                       bytes: 1 << 30))

        await host.releaseMemory()
        let after = await host.heldModel()
        XCTAssertNil(after)
    }

    /// Asked while a cancelled run is still unloading, it waits for the unload and reports nothing held.
    func testHeldModelWaitsForACancelledRunsUnload() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(loadingOpen: false)
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        let job = Task { try await host.run(models.request(.text), progress: { _ in }) }
        try await factory.waitUntilGenerating()
        let held = Task { await host.heldModel() }
        let deadline = ContinuousClock.now + .seconds(5)
        while await host.waitingCount == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        let waiting = await host.waitingCount
        XCTAssertEqual(waiting, 1, "must wait for the run in progress")
        job.cancel()
        factory.loading.open()
        await XCTAssertThrowsCancellation(try await job.value)

        let answer = await held.value
        XCTAssertNil(answer, "the cancelled run unloaded its pipeline before the answer")
    }
}
