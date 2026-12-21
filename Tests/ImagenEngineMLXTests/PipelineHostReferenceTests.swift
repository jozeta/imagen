import CoreGraphics
import Foundation
@testable import ImagenCore
import XCTest
@testable import ImagenEngineMLX

/// Create with reference images in the engine, with a fake in place of the package.
final class PipelineHostReferenceTests: XCTestCase {
    func testReferencesReachThePackageInOrderWithTheirPixelCeiling() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        let images = [TestImages.solid(64, 32), TestImages.solid(32, 96), TestImages.solid(48, 48)]

        let output = try await host.run(models.request(.reference(images: images), width: 80, height: 64),
                                        progress: { _ in })

        XCTAssertEqual([output.width, output.height], [80, 64], "the output has the request's size, not a reference's")
        let pipeline = try XCTUnwrap(factory.pipelines.first)
        XCTAssertEqual(pipeline.calls, ["reference 80x64 steps 4 seed 7"])
        XCTAssertEqual(pipeline.lastReferences?.sizes, ["64x32", "32x96", "48x48"])
        XCTAssertEqual(pipeline.lastReferences?.maxPixels, 524_288)
        XCTAssertEqual(pipeline.lastReferences?.maxPixels, ReferenceScaling.maxPixels)
    }

    func testNoneOrMoreThanThreeReferencesAreRejectedBeforeAnyModelLoads() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        for count in [0, 4] {
            let images = Array(repeating: TestImages.solid(32, 32), count: count)
            do {
                _ = try await host.run(models.request(.reference(images: images)), progress: { _ in })
                XCTFail("expected referenceCount for \(count)")
            } catch let error as MLXEngineError {
                XCTAssertEqual(error, .referenceCount(count))
            }
        }
        XCTAssertEqual(factory.made, [])
    }
}
