import XCTest
@testable import ImagenCore

/// Guidance and photo-only are Z-Image's alone; a photo-only model (the realism fine-tune) makes Uncensored photos and
/// nothing else, ahead of an equally ranked general model.
final class UncensoredModelChoiceTests: XCTestCase {
    let catalog = ModelCatalog.bundled

    private func withVariant(_ change: (inout ModelVariant) -> Void, from id: String) throws -> ModelCatalog {
        var variant = try XCTUnwrap(catalog.variant(id: id))
        variant.id = "changed"
        change(&variant)
        return try ModelCatalog(components: catalog.components, variants: catalog.variants + [variant])
    }

    func testGuidanceAndPhotoOnlyAreZImagesAlone() {
        for (id, change) in [("flux2-klein-4b-q4", { (variant: inout ModelVariant) in variant.guidance = 4 }),
                             ("sam2-1-tiny", { $0.photoOnly = true }),
                             ("zimage-turbo", { $0.guidance = 0.5 }),
                             ("zimage-turbo", { $0.guidance = 12 })] {
            XCTAssertThrowsError(try withVariant(change, from: id), id) {
                XCTAssertEqual($0 as? CatalogError, .wrongEngine("changed"))
            }
        }
        XCTAssertNoThrow(try withVariant({ $0.guidance = 4; $0.photoOnly = true }, from: "zimage-turbo"))
    }

    func testAPhotoOnlyModelMakesUncensoredPhotosOnly() throws {
        let both = try withVariant({ $0.photoOnly = true; $0.quality = .best }, from: "zimage-turbo-bf16")
        let installed: Set<String> = ["zimage-turbo-bf16", "changed"]
        let pick = { (style: Style) in
            try ModelSelector.select(style: style, task: .create, tier: .xlarge, catalog: both, installed: installed)
        }
        XCTAssertEqual(try pick(.adultPhoto).preferred.id, "changed", "ahead of the equally ranked general model")
        for style in [Style.adultPainting, .adultIllustration] {
            let selection = try pick(style)
            XCTAssertEqual(selection.preferred.id, "zimage-turbo-bf16", "\(style)")
            XCTAssertFalse(selection.fallbacks.contains { $0.id == "changed" }, "\(style)")
        }
        XCTAssertThrowsError(try ModelSelector.select(style: .adultPainting, task: .create, tier: .xlarge, catalog: both,
                                                      installed: ["changed"])) {
            XCTAssertEqual($0 as? SelectionError, .notInstalled(.create))
        }
    }

    /// Base (guidance 4, 28 steps, Better) and Beyond Reality (photo-only, 8 steps, Best) on Turbo's text encoder:
    /// each lists Turbo's component first and its own transformer second; measured on an M5 Pro.
    func testBaseAndBeyondRealityInTheCatalog() throws {
        let base = try XCTUnwrap(catalog.variant(id: "zimage-base"))
        let real = try XCTUnwrap(catalog.variant(id: "zimage-beyond-reality"))
        XCTAssertEqual(base.componentIDs, ["zimage-turbo-bf16", "zimage-base-transformer"])
        XCTAssertEqual(real.componentIDs, ["zimage-turbo-bf16", "zimage-beyond-reality-transformer"])
        XCTAssertEqual([base.guidance, real.guidance], [4, nil])
        XCTAssertEqual([base.defaultSteps, real.defaultSteps], [28, 8])
        XCTAssertEqual([base.quality, real.quality], [.better, .best])
        XCTAssertEqual([base.isPhotoOnly, real.isPhotoOnly], [false, true])
        XCTAssertFalse(base.hasProvisionalPeaks || real.hasProvisionalPeaks)
        let own = try XCTUnwrap(catalog.components.first { $0.id == "zimage-beyond-reality-transformer" })
        XCTAssertEqual(own.files.map(\.installRelativePath),
                       ["transformer/config.json", "transformer/diffusion_pytorch_model.safetensors"])
        let all: Set<String> = ["zimage-turbo", "zimage-turbo-bf16", "zimage-base", "zimage-beyond-reality"]
        let pick = { (style: Style) in
            try ModelSelector.select(style: style, task: .create, tier: .xlarge, catalog: self.catalog, installed: all)
        }
        XCTAssertEqual(try pick(.adultPhoto).preferred.id, "zimage-beyond-reality")
        XCTAssertEqual(try pick(.adultPainting).preferred.id, "zimage-turbo-bf16")
        XCTAssertEqual(try pick(.adultPainting).fallbacks.map(\.id), ["zimage-base", "zimage-turbo"])
    }

    /// A tier chosen below a model's own (Large on a 64 GB Mac) tries the tier's model first: larger ones come last and
    /// are never full-size-only, as on the FLUX ladder.
    func testLargerModelsAreNotTriedAtFullSizeFirst() throws {
        let all: Set<String> = ["zimage-turbo", "zimage-turbo-bf16", "zimage-base", "zimage-beyond-reality"]
        let large = try ModelSelector.select(style: .adultPhoto, task: .create, tier: .large, catalog: catalog,
                                             installed: all)
        XCTAssertEqual(large.preferred.id, "zimage-turbo")
        XCTAssertEqual(large.fullSizeOnly, [])
        let xlarge = try ModelSelector.select(style: .adultPhoto, task: .create, tier: .xlarge, catalog: catalog,
                                              installed: all)
        XCTAssertEqual(Set(xlarge.fullSizeOnly), ["zimage-turbo-bf16", "zimage-base", "zimage-beyond-reality"])
    }
}
