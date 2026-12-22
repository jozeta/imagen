import XCTest
@testable import ImagenCore

/// Settings → Models notes an installed model that is never used because a better one of the same kind is installed.
final class BetterModelNoteTests: XCTestCase {
    private let catalog = ModelCatalog.bundled

    private func better(_ id: String, installed: Set<String>, tier: MemoryTier) throws -> String? {
        ModelTable.betterInstalled(than: try XCTUnwrap(catalog.variant(id: id)), installed: installed, tier: tier,
                                   catalog: catalog)?.displayName
    }

    func testASmallerSegmenterIsNotedWhenALargerOneIsInstalled() throws {
        let both: Set = ["sam2-1-tiny", "sam2-1-large"]
        XCTAssertEqual(try better("sam2-1-tiny", installed: both, tier: .small), "SAM 2.1 Large")
        XCTAssertNil(try better("sam2-1-large", installed: both, tier: .small))
        XCTAssertNil(try better("sam2-1-tiny", installed: ["sam2-1-tiny"], tier: .small), "nothing better installed")
    }

    /// The tier decides: 4-bit is the Small tier's own model, so only a larger Mac passes it over.
    func testFLUXFollowsTheTier() throws {
        let both: Set = ["flux2-klein-4b-q4", "flux2-klein-4b-bf16"]
        XCTAssertEqual(try better("flux2-klein-4b-q4", installed: both, tier: .xlarge), "FLUX.2 Klein 4B (bf16)")
        XCTAssertNil(try better("flux2-klein-4b-q4", installed: both, tier: .small))
        XCTAssertNil(try better("flux2-klein-4b-bf16", installed: both, tier: .small), "4-bit isn't better")
    }

    /// Only models that do the same job: LaMa doesn't replace FLUX, which also makes images.
    func testModelsOfAnotherJobAreNeverCompared() throws {
        XCTAssertNil(try better("flux2-klein-4b-q4", installed: ["flux2-klein-4b-q4", "lama"], tier: .small))
        XCTAssertNil(try better("lama", installed: ["flux2-klein-9b-q8", "lama"], tier: .xlarge))
    }

    /// An Uncensored model still used for one of the styles (Beyond Reality only makes photos) is not noted.
    func testAnUncensoredModelUsedForAnyStyleIsKept() throws {
        let installed: Set = ["zimage-turbo-bf16", "zimage-beyond-reality"]
        XCTAssertNil(try better("zimage-turbo-bf16", installed: installed, tier: .xlarge), "paintings use it")
        XCTAssertEqual(try better("zimage-turbo", installed: ["zimage-turbo", "zimage-base"], tier: .xlarge),
                       "Z-Image Base")
    }

    func testTheRowsNote() {
        XCTAssertEqual(ModelRow.betterText("SAM 2.1 Large"), "SAM 2.1 Large is better and used instead. You can remove this one.")
    }

    /// Twins share their files: removing one removes the other, so neither is noted.
    func testATwinIsNeverNoted() throws {
        XCTAssertNil(try better("zimage-turbo", installed: ["zimage-turbo", "zimage-turbo-bf16"], tier: .xlarge))
    }

    /// Where the tier can't use either model, nothing replaces anything.
    func testNothingIsNotedWhereNothingIsPicked() throws {
        XCTAssertNil(try better("zimage-turbo", installed: ["zimage-turbo", "zimage-base"], tier: .medium))
        XCTAssertNil(try better("sam2-1-tiny", installed: ["sam2-1-tiny", "sam2-1-large"], tier: .unsupported))
    }

    /// The note names the model actually used, not just any better one.
    func testTheNoteNamesTheModelThatIsUsed() throws {
        let all: Set = ["flux2-klein-4b-q4", "flux2-klein-4b-q8", "flux2-klein-4b-bf16"]
        XCTAssertEqual(try better("flux2-klein-4b-q4", installed: all, tier: .xlarge), "FLUX.2 Klein 4B (bf16)")
    }

    /// 9B has no measured reference size at Extra large's 1536: 4B (bf16) still makes those images at full size.
    func testAModelStillUsedForSomeWorkAtFullSizeIsKept() throws {
        XCTAssertNil(try better("flux2-klein-4b-bf16", installed: ["flux2-klein-4b-bf16", "flux2-klein-9b-q8"],
                                tier: .xlarge))
    }
}
