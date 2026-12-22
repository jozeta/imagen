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

    func testCancelDuringLoadingStopsBeforeTheLastStepAndTheNextRunReloads() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(loadingOpen: false)
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        let job = Task { try await host.run(models.request(.text), progress: { _ in }) }
        try await factory.waitUntilGenerating()
        job.cancel()
        let pipeline = try XCTUnwrap(factory.pipelines.first)
        XCTAssertEqual(pipeline.unloads, 0, "the cancel handler must not touch the pipeline")
        factory.loading.open()
        await XCTAssertThrowsCancellation(try await job.value)

        XCTAssertLessThan(pipeline.completedSteps, 4)
        XCTAssertEqual(pipeline.unloads, 2, "unloaded in the step callback, then fully before the gate opens")
        _ = try await host.run(models.request(.text), progress: { _ in })
        XCTAssertEqual(factory.made.count, 2)
    }

    func testCancelWhileWaitingForAnotherRunLeavesThePipelineAlone() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(loadingOpen: false)
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        let first = Task { try await host.run(models.request(.text), progress: { _ in }) }
        try await factory.waitUntilGenerating()
        let second = Task { try await host.run(models.request(.text), progress: { _ in }) }
        while await host.waitingCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
        second.cancel()
        factory.loading.open()

        await XCTAssertThrowsCancellation(try await second.value)
        _ = try await first.value
        XCTAssertEqual(factory.made.count, 1)
        XCTAssertEqual(factory.pipelines[0].calls.count, 1)
        XCTAssertEqual(factory.pipelines[0].unloads, 0)
    }

    /// The package finished, so its models are intact: the result is dropped but the pipeline stays loaded.
    func testCancelAfterThePackageReturnedDropsTheResultAndKeepsThePipeline() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        let box = JobBox()

        let job = Task { try await host.run(models.request(.text), progress: { if $0 >= 1 { box.cancel() } }) }
        box.set(job)
        await XCTAssertThrowsCancellation(try await job.value)

        XCTAssertEqual(factory.pipelines[0].completedSteps, 4)
        XCTAssertEqual(factory.pipelines[0].unloads, 0)
        _ = try await host.run(models.request(.text), progress: { _ in })
        XCTAssertEqual(factory.made.count, 1)
    }

    func testReleaseMemoryUnloadsTheLoadedPipelineAndTheNextRunReloads() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        await host.releaseMemory() // nothing loaded yet: nothing to do
        _ = try await host.run(models.request(.text), progress: { _ in })
        await host.releaseMemory()
        await host.releaseMemory()

        XCTAssertEqual(factory.pipelines[0].unloads, 1)
        _ = try await host.run(models.request(.text), progress: { _ in })
        XCTAssertEqual(factory.made.count, 2)
    }

    /// A job deciding right after another was cancelled sees the memory once that job's unload has finished.
    func testReleaseMemoryWaitsForTheRunningJob() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(loadingOpen: false)
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        let released = Values()

        let job = Task { try await host.run(models.request(.text), progress: { _ in }) }
        try await factory.waitUntilGenerating()
        let release = Task {
            await host.releaseMemory()
            released.append(1)
        }
        while await host.waitingCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(released.all, [], "must wait for the run in progress")
        job.cancel()
        factory.loading.open()
        await XCTAssertThrowsCancellation(try await job.value)
        await release.value

        XCTAssertEqual(released.all, [1])
        XCTAssertEqual(factory.pipelines[0].unloads, 2, "the cancelled run's own unloads; nothing left loaded to release")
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

    /// A failed generation may leave the package half loaded (its text encoder object kept while ✨ Improve clears the
    /// shared encoder), so the pipeline is dropped and the next run builds a fresh one.
    func testPackageErrorsSurfaceAndUnloadThePipeline() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(failure: FakePipelineError.boom)
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })

        do {
            _ = try await host.run(models.request(.text), progress: { _ in })
            XCTFail("expected the package's error")
        } catch {
            XCTAssertEqual(error as? FakePipelineError, .boom)
        }
        XCTAssertEqual(factory.pipelines.first?.unloads, 1)
        factory.failure = nil
        _ = try await host.improve(models.improveRequest()) { _ in true }
        _ = try await host.run(models.request(.text), progress: { _ in })
        XCTAssertEqual(factory.made.count, 2, "Improve and the next run use a fresh pipeline")
        XCTAssertEqual(factory.pipelines[1].calls, ["text 64x64 steps 4 seed 7"])
    }

    /// The job runner turns a missing model file into "download it again" (`JobError.modelMissing`).
    func testOnlyMissingModelFilesCountAsAMissingModel() {
        XCTAssertTrue(MLXEngineError.modelsMissing(variantID: "v").isModelMissing)
        XCTAssertFalse(MLXEngineError.noTextEncoder(variantID: "v").isModelMissing)
        XCTAssertFalse(MLXEngineError.inputSizeMismatch.isModelMissing)
    }

    func testErrorsDescribeThemselves() {
        XCTAssertNotNil(MLXEngineError.modelsMissing(variantID: "v").errorDescription)
        XCTAssertNotNil(MLXEngineError.invalidSize(width: 1, height: 1).errorDescription)
        XCTAssertNotNil(MLXEngineError.inputSizeMismatch.errorDescription)
        XCTAssertNotNil(MLXEngineError.maskUnusable.errorDescription)
        XCTAssertNotNil(MLXEngineError.unexpectedOutputSize(width: 1, height: 1).errorDescription)
        XCTAssertNotNil(MLXEngineError.noTextEncoder(variantID: "v").errorDescription)
        XCTAssertNotNil(MLXEngineError.referenceCount(4).errorDescription)
        XCTAssertNotNil(MLXEngineError.unexpectedFile(variantID: "v", name: "x").errorDescription)
        XCTAssertFalse(MLXEngineError.unexpectedFile(variantID: "v", name: "x").isModelMissing)
    }
}

/// Fails unless `expression` throws `CancellationError`.
func XCTAssertThrowsCancellation<T>(_ expression: @autoclosure () async throws -> T,
                                    file: StaticString = #filePath, line: UInt = #line) async {
    do {
        _ = try await expression()
        XCTFail("expected CancellationError", file: file, line: line)
    } catch {
        XCTAssertTrue(error is CancellationError, "got \(error)", file: file, line: line)
    }
}
