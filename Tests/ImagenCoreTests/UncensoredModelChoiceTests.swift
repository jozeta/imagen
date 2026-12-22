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
}
