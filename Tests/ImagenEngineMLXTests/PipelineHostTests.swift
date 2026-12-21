import CoreGraphics
import Foundation
@testable import ImagenCore
import XCTest
@testable import ImagenEngineMLX

/// The engine's own logic, with a fake in place of the MLX package: no GPU and no models needed.
final class PipelineHostTests: XCTestCase {
    func testMissingModelsThrowBeforeAnyPipelineIsMade() async throws {
        let models = try EngineTestModels(self, installed: false)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        do {
            _ = try await host.run(models.request(.text), progress: { _ in })
            XCTFail("expected modelsMissing")
        } catch let error as MLXEngineError {
            XCTAssertEqual(error, .modelsMissing(variantID: models.variant.id))
        }
        XCTAssertEqual(factory.made, [])
    }

    func testCreateUsesTheVariantsQuantizationAndTextEncoderFolder() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        let image = try await host.run(models.request(.text, width: 64, height: 32), progress: { _ in })

        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 32)
        let setup = try XCTUnwrap(factory.made.first)
        XCTAssertEqual(setup.quantization, .q8)
        XCTAssertEqual(setup.modelsRoot, models.store.root)
        XCTAssertEqual(setup.textEncoderDirectory.standardizedFileURL,
                       models.store.directory(for: models.textEncoder).standardizedFileURL)
        XCTAssertEqual(factory.pipelines.first?.calls, ["text 64x32 steps 4 seed 7"])
    }

    func testProgressIsTheStepFraction() async throws {
        let models = try EngineTestModels(self)
        let host = PipelineHost(catalog: models.catalog, factory: { [factory = FakeFactory()] in try factory.make($0) })
        let seen = Values()

        _ = try await host.run(models.request(.text), progress: { seen.append($0) })

        XCTAssertEqual(seen.all, [0.25, 0.5, 0.75, 1])
    }

    func testPipelineIsReusedForTheSameVariant() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        _ = try await host.run(models.request(.text), progress: { _ in })
        _ = try await host.run(models.request(.text), progress: { _ in })

        XCTAssertEqual(factory.made.count, 1)
        XCTAssertEqual(factory.pipelines[0].calls.count, 2)
    }

    func testAnotherVariantUnloadsTheLoadedOne() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        _ = try await host.run(models.request(.text), progress: { _ in })
        _ = try await host.run(models.request(.text, variant: models.otherVariant), progress: { _ in })

        XCTAssertEqual(factory.made.map(\.variantID), [models.variant.id, models.otherVariant.id])
        XCTAssertEqual(factory.pipelines[0].unloads, 1)
        XCTAssertEqual(factory.pipelines[1].unloads, 0)
    }

    func testCancelUnloadsThrowsCancellationAndTheNextRunReloads() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(waitForUnload: true)
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        let job = Task { try await host.run(models.request(.text), progress: { _ in }) }
        try await factory.waitUntilGenerating()
        job.cancel()
        do {
            _ = try await job.value
            XCTFail("expected CancellationError")
        } catch {
            XCTAssertTrue(error is CancellationError, "got \(error)")
        }
        XCTAssertEqual(factory.pipelines[0].unloads, 1)

        factory.waitForUnload = false
        _ = try await host.run(models.request(.text), progress: { _ in })
        XCTAssertEqual(factory.made.count, 2)
    }

    func testRunsNeverOverlap() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(stepDelay: .milliseconds(20))
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        async let first = host.run(models.request(.text), progress: { _ in })
        async let second = host.run(models.request(.text), progress: { _ in })
        _ = try await (first, second)

        XCTAssertEqual(factory.maxConcurrent, 1)
    }

    func testInpaintGetsAFeatheredMaskAndTheSourceImage() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        let image = TestImages.solid(96, 96)
        let mask = TestImages.square(96, inset: 32)

        let output = try await host.run(models.request(.inpaint(image: image, mask: mask), width: 96, height: 96),
                                        progress: { _ in })

        XCTAssertEqual(output.width, 96)
        let sent = try XCTUnwrap(factory.pipelines.first?.lastMask)
        XCTAssertEqual(sent.width, 96)
        XCTAssertEqual(TestImages.grey(sent, x: 48, y: 48), 255, accuracy: 2)
        XCTAssertEqual(TestImages.grey(sent, x: 0, y: 0), 0, accuracy: 2)
        let edge = TestImages.grey(sent, x: 32, y: 48) // σ = 96 / 30 ≈ 3.2 px: the hard edge is now about half grey
        XCTAssertGreaterThan(edge, 60)
        XCTAssertLessThan(edge, 200)
        XCTAssertEqual(factory.pipelines.first?.calls, ["inpaint 96x96 steps 4 seed 7"])
    }

    func testInstructSendsTheImage() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        _ = try await host.run(models.request(.instruct(image: TestImages.solid(48, 32)), width: 48, height: 32),
                               progress: { _ in })

        XCTAssertEqual(factory.pipelines.first?.calls, ["instruct 48x32 steps 4 seed 7"])
    }

    func testSizesThatAreNotMultiplesOf16AreRejected() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        for (width, height) in [(100, 64), (64, 0), (-16, 64)] {
            do {
                _ = try await host.run(models.request(.text, width: width, height: height), progress: { _ in })
                XCTFail("expected invalidSize for \(width)x\(height)")
            } catch let error as MLXEngineError {
                XCTAssertEqual(error, .invalidSize(width: width, height: height))
            }
        }
        XCTAssertEqual(factory.made, [])
    }

    func testInputImageOfAnotherSizeIsRejected() async throws {
        let models = try EngineTestModels(self)
        let host = PipelineHost(catalog: models.catalog, factory: { [factory = FakeFactory()] in try factory.make($0) })
        let inputs: [EngineInput] = [
            .instruct(image: TestImages.solid(32, 32)),
            .inpaint(image: TestImages.solid(64, 64), mask: TestImages.square(32, inset: 8)),
        ]

        for input in inputs {
            do {
                _ = try await host.run(models.request(input, width: 64, height: 64), progress: { _ in })
                XCTFail("expected inputSizeMismatch")
            } catch let error as MLXEngineError {
                XCTAssertEqual(error, .inputSizeMismatch)
            }
        }
    }

    func testOutputOfAnotherSizeIsAnError() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(outputSize: (32, 32))
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        do {
            _ = try await host.run(models.request(.text, width: 64, height: 64), progress: { _ in })
            XCTFail("expected unexpectedOutputSize")
        } catch let error as MLXEngineError {
            XCTAssertEqual(error, .unexpectedOutputSize(width: 32, height: 32))
        }
    }

    func testPackageErrorsSurfaceAndKeepThePipeline() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(failure: FakePipelineError.boom)
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        do {
            _ = try await host.run(models.request(.text), progress: { _ in })
            XCTFail("expected the package's error")
        } catch {
            XCTAssertEqual(error as? FakePipelineError, .boom)
        }
        factory.failure = nil
        _ = try await host.run(models.request(.text), progress: { _ in })
        XCTAssertEqual(factory.made.count, 1)
    }

    func testErrorsDescribeThemselves() {
        XCTAssertNotNil(MLXEngineError.modelsMissing(variantID: "v").errorDescription)
        XCTAssertNotNil(MLXEngineError.invalidSize(width: 1, height: 1).errorDescription)
        XCTAssertNotNil(MLXEngineError.inputSizeMismatch.errorDescription)
        XCTAssertNotNil(MLXEngineError.maskUnusable.errorDescription)
        XCTAssertNotNil(MLXEngineError.unexpectedOutputSize(width: 1, height: 1).errorDescription)
        XCTAssertNotNil(MLXEngineError.noTextEncoder(variantID: "v").errorDescription)
    }
}
