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
