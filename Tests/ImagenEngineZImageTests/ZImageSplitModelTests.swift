import CoreGraphics
import Foundation
@testable import ImagenCore
@testable import ImagenEngineZImage
import XCTest

/// Z-Image models with their own transformer (Base, the realism fine-tune) on Turbo's text encoder, VAE and tokenizer,
/// and Base's classifier-free guidance with a fixed negative prompt.
final class ZImageSplitModelTests: XCTestCase {
    private struct Models {
        let catalog: ModelCatalog
        let store: ModelStore
        let variant: ModelVariant
    }

    /// Turbo's folder (everything) and a second folder with only a transformer (and Base's scheduler).
    private func models(guidance: Double?) throws -> Models {
        let base = try ZImageTestModels(self)
        let files = ["transformer/model.safetensors", "scheduler/scheduler_config.json"].map {
            ModelFile(path: $0, size: 3, sha256: String(repeating: "c", count: 64), installName: nil)
        }
        let own = ModelComponent(id: "zimage-own", role: .transformer, repo: "test/zimage-own",
                                 revision: String(repeating: "d", count: 40), installPath: "test/zimage-own", files: files)
        var variant = base.variant
        variant.id = "zimage-own-test"
        variant.componentIDs = [base.component.id, own.id]
        variant.guidance = guidance
        let catalog = try ModelCatalog(components: [base.component, own], variants: [base.variant, variant])
        for file in files {
            let url = base.store.directory(for: own).appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("abc".utf8).write(to: url)
        }
        try base.store.writeVerifiedMarker(for: own)
        return Models(catalog: catalog, store: base.store, variant: variant)
    }

    private func run(_ models: Models) async throws -> FakeZImageDriver {
        let factory = FakeZImageFactory()
        let host = ZImageHost(catalog: models.catalog, factory: factory.make)
        let request = EngineRequest(variant: models.variant, modelDirectory: models.store.root, input: .text,
                                    prompt: "a lighthouse", width: 64, height: 64, steps: 28, seed: 7)
        _ = try await host.run(request, progress: { _ in })
        return try XCTUnwrap(factory.made.first)
    }

    func testTheTransformerComesFromTheModelsOwnFolder() async throws {
        let models = try models(guidance: nil)
        let driver = try await run(models)
        let folders = try XCTUnwrap(driver.folders.first)
        let components = models.catalog.components(of: models.variant)
        XCTAssertEqual(folders.snapshot.standardizedFileURL, models.store.directory(for: components[0]).standardizedFileURL)
        XCTAssertEqual(folders.transformer.standardizedFileURL,
                       models.store.directory(for: components[1]).standardizedFileURL)
    }

    func testTurboRunsWithoutGuidanceOrNegativePrompt() async throws {
        let turbo = try ZImageTestModels(self)
        let factory = FakeZImageFactory()
        _ = try await ZImageHost(catalog: turbo.catalog, factory: factory.make).run(turbo.request(), progress: { _ in })
        let driver = try XCTUnwrap(factory.made.first)
        let generation = try XCTUnwrap(driver.generations.first)
        XCTAssertEqual(generation.guidance, 0)
        XCTAssertNil(generation.negativePrompt)
        XCTAssertEqual(driver.folders.first?.transformer, driver.folders.first?.snapshot, "one folder for everything")
    }

    func testBaseRunsWithItsGuidanceAndTheNegativePrompt() async throws {
        let driver = try await run(try models(guidance: 4))
        let generation = try XCTUnwrap(driver.generations.first)
        XCTAssertEqual(generation.guidance, 4)
        XCTAssertEqual(generation.negativePrompt, ZImageHost.negativePrompt)
        XCTAssertEqual(generation.steps, 28)
        for word in ["blurry", "deformed", "watermark"] {
            XCTAssertTrue(ZImageHost.negativePrompt.contains(word), word)
        }
    }

    func testBaseAddsTheChosenAvoidPhrasesToItsNegativePrompt() async throws {
        let models = try models(guidance: 4)
        let factory = FakeZImageFactory()
        var request = EngineRequest(variant: models.variant, modelDirectory: models.store.root, input: .text,
                                    prompt: "a lighthouse", width: 64, height: 64, steps: 28, seed: 7)
        request.avoid = [.plasticSkin, .cartoonLook]
        _ = try await ZImageHost(catalog: models.catalog, factory: factory.make).run(request, progress: { _ in })
        let generation = try XCTUnwrap(factory.made.first?.generations.first)
        XCTAssertEqual(generation.negativePrompt, ZImageHost.negativePrompt + ", " + AvoidChoice.plasticSkin.phrase
            + ", " + AvoidChoice.cartoonLook.phrase)
    }

    func testTurboIgnoresAvoidChoices() async throws {
        let turbo = try ZImageTestModels(self)
        let factory = FakeZImageFactory()
        var request = turbo.request()
        request.avoid = [.plasticSkin]
        _ = try await ZImageHost(catalog: turbo.catalog, factory: factory.make).run(request, progress: { _ in })
        XCTAssertNil(try XCTUnwrap(factory.made.first?.generations.first).negativePrompt)
    }
}
