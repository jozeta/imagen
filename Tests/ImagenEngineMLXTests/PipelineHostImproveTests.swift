import CoreGraphics
import Foundation
@testable import ImagenCore
import XCTest
@testable import ImagenEngineMLX

/// ✨ Improve prompt in the engine, with a fake in place of the package's text encoder.
final class PipelineHostImproveTests: XCTestCase {
    func testImproveStreamsTheCleanedTextAndUnloadsTheEncoderAfter() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        let seen = Texts()

        let text = try await host.improve(models.improveRequest()) { seen.append($0); return true }

        XCTAssertEqual(text, "A black dog in a sunlit park.")
        XCTAssertEqual(seen.all, ["A black dog", "A black dog in a sunlit park."], "only changed, non-empty text")
        let setup = try XCTUnwrap(factory.made.first)
        XCTAssertEqual(setup.textEncoderDirectory.standardizedFileURL,
                       models.store.directory(for: models.textEncoder).standardizedFileURL)
        let pipeline = try XCTUnwrap(factory.pipelines.first)
        XCTAssertEqual(pipeline.improvements, [Improvement(systemPrompt: "Rewrite it.", prompt: "a black dog",
                                                           maxTokens: 200, seed: 9)])
        XCTAssertEqual(pipeline.textModelUnloads, 1)
        XCTAssertEqual(pipeline.unloads, 0, "the image models stay as they were")
    }

    func testImproveWithMissingModelsThrowsBeforeAnyPipelineIsMade() async throws {
        let models = try EngineTestModels(self, installed: false)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        do {
            _ = try await host.improve(models.improveRequest()) { _ in true }
            XCTFail("expected modelsMissing")
        } catch let error as MLXEngineError {
            XCTAssertEqual(error, .modelsMissing(variantID: models.variant.id))
        }
        XCTAssertEqual(factory.made, [])
    }

    func testFalseFromOnTextStopsImproveAsACancel() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(improveChunks: ["A black ", "dog ", "in a ", "park."])
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        await XCTAssertThrowsCancellation(try await host.improve(models.improveRequest()) { _ in false })

        let pipeline = try XCTUnwrap(factory.pipelines.first)
        XCTAssertEqual(pipeline.chunksSent, 1, "the package was told to stop at the first chunk")
        XCTAssertEqual(pipeline.textModelUnloads, 1)
    }

    func testCancellingTheTaskStopsImproveAndUnloadsTheEncoder() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(loadingOpen: false)
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        let seen = Texts()

        let job = Task { try await host.improve(models.improveRequest()) { seen.append($0); return true } }
        try await factory.waitUntilGenerating()
        job.cancel()
        factory.loading.open()

        await XCTAssertThrowsCancellation(try await job.value)
        XCTAssertEqual(seen.all, [], "nothing reaches the caller after a cancel")
        XCTAssertEqual(factory.pipelines.first?.textModelUnloads, 1)
    }

    func testImproveAndGenerationsNeverOverlap() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(stepDelay: .milliseconds(20))
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        async let image = host.run(models.request(.text), progress: { _ in })
        async let text = host.improve(models.improveRequest()) { _ in true }
        async let again = host.improve(models.improveRequest()) { _ in true }
        _ = try await (image, text, again)

        XCTAssertEqual(factory.maxConcurrent, 1)
        XCTAssertEqual(factory.made.count, 1, "the same variant's pipeline serves both")
    }

    func testPackageErrorsDuringImproveSurfaceAndStillUnloadTheEncoder() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(failure: FakePipelineError.boom)
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        do {
            _ = try await host.improve(models.improveRequest()) { _ in true }
            XCTFail("expected the package's error")
        } catch {
            XCTAssertEqual(error as? FakePipelineError, .boom)
        }
        XCTAssertEqual(factory.pipelines.first?.textModelUnloads, 1)
    }
}

/// Thread-safe list of texts seen from callbacks.
final class Texts: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var texts: [String] = []

    var all: [String] { lock.withLock { texts } }
    func append(_ text: String) { lock.withLock { texts.append(text) } }
}
