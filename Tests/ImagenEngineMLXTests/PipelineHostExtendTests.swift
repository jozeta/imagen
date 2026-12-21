import CoreGraphics
import Foundation
@testable import ImagenCore
import XCTest
@testable import ImagenEngineMLX

/// Extend in the engine, with a fake in place of the package.
final class PipelineHostExtendTests: XCTestCase {
    private func extendInput(canvas: (Int, Int) = (96, 64), mask: (Int, Int) = (96, 64),
                             reference: (Int, Int) = (48, 64)) -> EngineInput {
        .extend(canvas: TestImages.solid(canvas.0, canvas.1), mask: TestImages.whiteMask(mask.0, mask.1),
                reference: TestImages.solid(reference.0, reference.1))
    }

    func testExtendReachesThePackageWithItsOwnMaskUnchanged() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        let input = extendInput()
        guard case let .extend(_, mask, _) = input else { return XCTFail("not an extend input") }

        let output = try await host.run(models.request(input, width: 96, height: 64), progress: { _ in })

        XCTAssertEqual([output.width, output.height], [96, 64])
        let pipeline = try XCTUnwrap(factory.pipelines.first)
        XCTAssertEqual(pipeline.calls, ["extend 96x64 steps 4 seed 7"])
        let sent = try XCTUnwrap(pipeline.lastExtend)
        XCTAssertTrue(sent.mask === mask, "Extend's mask already has its ramp: not feathered again")
        XCTAssertEqual([sent.reference.width, sent.reference.height], [48, 64], "the reference keeps its own size")
    }

    func testACanvasOrMaskOfAnotherSizeIsRejectedBeforeAnyModelLoads() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        for input in [extendInput(canvas: (64, 64)), extendInput(mask: (96, 32))] {
            do {
                _ = try await host.run(models.request(input, width: 96, height: 64), progress: { _ in })
                XCTFail("expected inputSizeMismatch")
            } catch let error as MLXEngineError {
                XCTAssertEqual(error, .inputSizeMismatch)
            }
        }
        XCTAssertEqual(factory.made, [])
    }

    func testCancelDuringExtendUnloadsAsForInpaint() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(loadingOpen: false)
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        let input = extendInput()

        let job = Task { try await host.run(models.request(input, width: 96, height: 64), progress: { _ in }) }
        try await factory.waitUntilGenerating()
        job.cancel()
        factory.loading.open()
        await XCTAssertThrowsCancellation(try await job.value)

        let pipeline = try XCTUnwrap(factory.pipelines.first)
        XCTAssertLessThan(pipeline.completedSteps, 4)
        XCTAssertEqual(pipeline.unloads, 2, "unloaded in the step callback, then fully before the gate opens")
    }

    func testExtendAndImproveNeverOverlap() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(stepDelay: .milliseconds(5))
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        let input = extendInput()
        async let extended = host.run(models.request(input, width: 96, height: 64), progress: { _ in })
        async let improved = host.improve(models.improveRequest()) { _ in true }
        _ = try await (extended, improved)
        XCTAssertEqual(factory.maxConcurrent, 1)
    }
}
