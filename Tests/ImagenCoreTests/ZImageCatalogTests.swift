import XCTest
@testable import ImagenCore

/// The catalog's Z-Image Turbo: one adult, create-only variant on its own engine, pinned to the mlx-community bf16
/// snapshot (the spike of 2026-12-22), and the rules that keep it apart from FLUX.
final class ZImageCatalogTests: XCTestCase {
    static let id = "zimage-turbo"
    static let revision = "0855b22d6384adae91cc365621c7c8f12c602070"

    func testZImageTurboIsAnAdultCreateOnlyVariant() throws {
        let variant = try XCTUnwrap(ModelCatalog.bundled.variant(id: Self.id))
        XCTAssertEqual(variant.engine, .zImage)
        XCTAssertEqual(ModelEngine.zImage.rawValue, "zimage")
        XCTAssertFalse(ModelEngine.zImage.isCoreML)
        XCTAssertEqual(variant.tasks, [.create])
        XCTAssertTrue(variant.isAdult)
        XCTAssertEqual(variant.quantization, .q4)
        XCTAssertEqual(variant.defaultSteps, 8)
        XCTAssertEqual(variant.licence, "Apache-2.0")
        XCTAssertNil(variant.needsAccount)
        XCTAssertEqual(variant.displayName, "Z-Image Turbo (4-bit)")
        for other in ModelCatalog.bundled.variants where other.engine != .zImage {
            XCTAssertFalse(other.isAdult, other.id)
        }
    }

    /// Measured (`scripts/measure-zimage-peaks.sh`, two runs per side, the higher run + the runs' difference); the
    /// bf16 weights load before the DiT is made int4, which sets the peak, so it needs a Large (48 GB) Mac.
    func testZImageRecommendedTier() throws {
        let variant = try XCTUnwrap(ModelCatalog.bundled.variant(id: Self.id))
        XCTAssertNotEqual(variant.provisionalPeaks, true, "measured, not estimated")
        XCTAssertEqual(variant.peaks.filter { $0.kind == .create }.map(\.side), [768, 1024, 1536])
        XCTAssertEqual(variant.peaks.filter { $0.kind == .replace }.map(\.side), [768, 1024, 1536])
        XCTAssertEqual(variant.peaks.first { $0.side == 1024 }?.bytes, 42_879_754_112)
        XCTAssertEqual(WorkSizes.recommendedTier(for: variant), .large)
    }

    func testEveryZImageFileIsPinned() throws {
        let catalog = ModelCatalog.bundled
        let variant = try XCTUnwrap(catalog.variant(id: Self.id))
        let components = catalog.components(of: variant)
        XCTAssertEqual(components.map(\.id), ["zimage-turbo-bf16"])
        let component = try XCTUnwrap(components.first)
        XCTAssertEqual(component.repo, "mlx-community/Z-Image-Turbo-bf16")
        XCTAssertEqual(component.revision, Self.revision)
        XCTAssertEqual(component.installPath, "mlx-community/Z-Image-Turbo-bf16")
        XCTAssertEqual(component.files.count, 19)
        for folder in ["scheduler", "text_encoder", "tokenizer", "transformer", "vae"] {
            XCTAssertTrue(component.files.contains { $0.path.hasPrefix(folder + "/") }, folder)
        }
        XCTAssertEqual(catalog.downloadSize(of: variant), 20_538_488_435)
        XCTAssertEqual(component.files.first { $0.path == "vae/diffusion_pytorch_model.safetensors" }?.sha256,
                       "f5b59a26851551b67ae1fe58d32e76486e1e812def4696a4bea97f16604d40a3")
    }

    func testCatalogRefusesAZImageVariantThatEdits() throws {
        let json = try Self.catalogJSON { variant in
            variant["tasks"] = ["create", "replace"]
        }
        XCTAssertThrowsError(try ModelCatalog.decode(json)) {
            XCTAssertEqual($0 as? CatalogError, .wrongEngine(Self.id))
        }
    }

    func testCatalogRefusesAZImageVariantThatIsNotAdult() throws {
        let json = try Self.catalogJSON { variant in variant["adult"] = nil }
        XCTAssertThrowsError(try ModelCatalog.decode(json)) {
            XCTAssertEqual($0 as? CatalogError, .wrongEngine(Self.id))
        }
    }

    func testCatalogRefusesAnAdultFluxVariant() throws {
        let json = try Self.catalogJSON(variantID: "flux2-klein-4b-q4") { variant in variant["adult"] = true }
        XCTAssertThrowsError(try ModelCatalog.decode(json)) {
            XCTAssertEqual($0 as? CatalogError, .wrongEngine("flux2-klein-4b-q4"))
        }
    }

    /// The bundled catalog with one variant changed.
    static func catalogJSON(variantID: String = id, change: (inout [String: Any]) -> Void) throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/ImagenCore/Resources/catalog.json")
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var variants = try XCTUnwrap(root["variants"] as? [[String: Any]])
        let index = try XCTUnwrap(variants.firstIndex { $0["id"] as? String == variantID })
        change(&variants[index])
        root["variants"] = variants
        return try JSONSerialization.data(withJSONObject: root)
    }
}
