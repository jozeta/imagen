import XCTest
@testable import ImagenCore

final class ProfilePresetTests: XCTestCase {
    func testUserTextComesFirst() throws {
        let styled = try ProfilePreset.styledPrompt("  a fox  ", style: .mangaAnime, task: .create)
        XCTAssertTrue(styled.hasPrefix("a fox"))
        XCTAssertNotEqual(styled, "a fox")                 // style was added
    }

    func testEmptyPromptRejectedExceptRemove() throws {
        XCTAssertThrowsError(try ProfilePreset.styledPrompt(" ", style: .standard, task: .create)) {
            XCTAssertEqual($0 as? PromptError, .empty) }
        XCTAssertFalse(try ProfilePreset.styledPrompt("", style: .standard, task: .remove).isEmpty)
    }

    func testEmptyPromptRejectedForReplaceAndInstruct() {
        for task in [ImageTask.replace, .instruct] {
            XCTAssertThrowsError(try ProfilePreset.styledPrompt("\n\t ", style: .art, task: task)) {
                XCTAssertEqual($0 as? PromptError, .empty) }
        }
    }

    func testReplacePlacesObjectInCentre() throws {
        let styled = try ProfilePreset.styledPrompt(" a small wooden boat ", style: .standard, task: .replace)
        XCTAssertTrue(styled.hasPrefix("a small wooden boat, in the centre of the picture"))
        XCTAssertTrue(styled.contains("in the centre of the picture"))
        XCTAssertTrue(styled.contains("matching the surrounding scene's light and perspective"))
    }

    /// Replace never adds a style's own look (Replace spike, 2026-12-22): Photo styles get fixed photographic words
    /// (Black & white monochrome ones), every other style the drawn match, so a cartoon gets a cartoon object.
    /// FLUX's Replace (every style but the Uncensored ones, which Z-Image runs: `UncensoredReplaceTests`).
    func testReplaceMatchesThePictureBySectionOnly() throws {
        for style in Style.allCases where !style.isAdult {
            let styled = try ProfilePreset.styledPrompt("a sign saying \"OPEN\"", style: style, task: .replace)
            let expected = style.family != .photo ? ProfilePreset.drawnReplaceMatch
                : style == .blackAndWhite ? ProfilePreset.monochromeReplaceLook : ProfilePreset.photoReplaceLook
            XCTAssertEqual(styled, "a sign saying \"OPEN\", \(ProfilePreset.replacePlacement), \(expected)", "\(style)")
        }
    }

    func testRemoveIgnoresUserTextAndRemovesTheObjectWhenNothingIsNamed() throws {
        XCTAssertEqual(try ProfilePreset.styledPrompt("a dog", style: .standard, task: .remove), "remove the object")
    }

    func testRemoveWithATargetAsksToRemoveIt() throws {
        let styled = try ProfilePreset.styledPrompt("ignored", style: .standard, task: .remove, removeTarget: "  bench \n")
        XCTAssertEqual(styled, "remove the bench")
    }

    func testRemoveTargetIsCutToAHundredCharacters() throws {
        let styled = try ProfilePreset.styledPrompt("", style: .standard, task: .remove,
                                                    removeTarget: String(repeating: "b", count: 150))
        XCTAssertEqual(styled, "remove the " + String(repeating: "b", count: 100))
    }

    func testEmptyRemoveTargetUsesTheFillPrompt() throws {
        let fill = try ProfilePreset.styledPrompt("", style: .standard, task: .remove)
        XCTAssertEqual(try ProfilePreset.styledPrompt("", style: .standard, task: .remove, removeTarget: "  "), fill)
        XCTAssertEqual(try ProfilePreset.styledPrompt("", style: .standard, task: .remove, removeTarget: nil), fill)
    }

    func testRemoveTargetOnlyCountsForRemove() throws {
        let plain = try ProfilePreset.styledPrompt("a boat", style: .standard, task: .replace)
        XCTAssertEqual(try ProfilePreset.styledPrompt("a boat", style: .standard, task: .replace, removeTarget: "bench"), plain)
    }

    func testEveryStyleStylesThePromptDifferently() throws {
        let styled = try Style.allCases.map { try ProfilePreset.styledPrompt("a fox", style: $0, task: .create) }
        XCTAssertEqual(Set(styled).count, Style.allCases.count)
    }

    func testTooLong() {
        XCTAssertThrowsError(try ProfilePreset.styledPrompt(String(repeating: "a", count: 2001), style: .art, task: .create)) {
            XCTAssertEqual($0 as? PromptError, .tooLong(max: 2000)) }
        XCTAssertNoThrow(try ProfilePreset.styledPrompt(String(repeating: "a", count: 2000), style: .art, task: .create))
    }

    func testExtendWithoutTextGetsTheNeutralScene() throws {
        for style in [Style.standard, .watercolour, .neonSign] {
            XCTAssertEqual(try ProfilePreset.styledPrompt(" \n ", style: style, task: .extend),
                           "One continuous, seamless image of the same scene, with consistent lighting, perspective, "
                               + "colours and style throughout")
        }
    }

    func testExtendWithTextKeepsItAndAddsContinuityButNoStyle() throws {
        for style in [Style.standard, .watercolour, .neonSign] {
            XCTAssertEqual(try ProfilePreset.styledPrompt("  a beach at sunset ", style: style, task: .extend),
                           "a beach at sunset, one continuous seamless image, consistent lighting, perspective and colours")
        }
        XCTAssertThrowsError(try ProfilePreset.styledPrompt(String(repeating: "a", count: 2001), style: .art, task: .extend)) {
            XCTAssertEqual($0 as? PromptError, .tooLong(max: 2000)) }
    }

    func testRemoveUsesReplaceWork() {
        XCTAssertEqual(ImageTask.create.workKind, .create)
        XCTAssertEqual(ImageTask.replace.workKind, .replace)
        XCTAssertEqual(ImageTask.remove.workKind, .replace)
        XCTAssertEqual(ImageTask.instruct.workKind, .instruct)
        XCTAssertEqual(ImageTask.extend.workKind, .extend)
    }

    func testAspectRatioSizes() {
        let expected: [Int: (Int, Int)] = [512: (608, 416), 768: (912, 624), 1024: (1216, 832),
                                           1536: (1824, 1248), 2048: (2432, 1664)]
        for (side, (long, short)) in expected {
            XCTAssertTrue(AspectRatio.square.size(side: side) == (side, side))
            XCTAssertTrue(AspectRatio.landscape.size(side: side) == (long, short), "landscape \(side)")
            XCTAssertTrue(AspectRatio.portrait.size(side: side) == (short, long), "portrait \(side)")
            for ratio in AspectRatio.allCases {
                let size = ratio.size(side: side)
                XCTAssertEqual(size.width % 16, 0)
                XCTAssertEqual(size.height % 16, 0)
            }
        }
    }

    @MainActor func testTheReplaceNoteFollowsTheStylesFamily() {
        XCTAssertTrue(StudioState.replaceNote(style: .standard).hasPrefix("Made as a photograph."))
        XCTAssertTrue(StudioState.replaceNote(style: .text).contains("Generate Image"))
        for style in Style.allCases where style.family != .photo && !style.isAdult {
            XCTAssertTrue(StudioState.replaceNote(style: style).contains("For a photo, choose a Photo style"), "\(style)")
        }
        let drawn = Style.allCases.first { $0.family != .photo }!
        XCTAssertTrue(StudioState.replaceNote(style: drawn).hasPrefix("Drawn to match the picture."))
        XCTAssertTrue(StudioState.replaceNote(style: drawn).hasSuffix("use Edit by instruction."))
    }
}
