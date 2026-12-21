import XCTest
@testable import ImagenCore

final class ProfilePresetTests: XCTestCase {
    func testUserTextComesFirst() throws {
        let styled = try ProfilePreset.styledPrompt("  a fox  ", profile: .mangaAnime, task: .create)
        XCTAssertTrue(styled.hasPrefix("a fox"))
        XCTAssertNotEqual(styled, "a fox")                 // style was added
    }

    func testEmptyPromptRejectedExceptRemove() throws {
        XCTAssertThrowsError(try ProfilePreset.styledPrompt(" ", profile: .photo, task: .create)) {
            XCTAssertEqual($0 as? PromptError, .empty) }
        XCTAssertFalse(try ProfilePreset.styledPrompt("", profile: .photo, task: .remove).isEmpty)
    }

    func testEmptyPromptRejectedForReplaceAndInstruct() {
        for task in [ImageTask.replace, .instruct] {
            XCTAssertThrowsError(try ProfilePreset.styledPrompt("\n\t ", profile: .art, task: task)) {
                XCTAssertEqual($0 as? PromptError, .empty) }
        }
    }

    func testReplacePlacesObjectInCentre() throws {
        let styled = try ProfilePreset.styledPrompt(" a small wooden boat ", profile: .photo, task: .replace)
        XCTAssertTrue(styled.hasPrefix("a small wooden boat, in the centre of the picture"))
        XCTAssertTrue(styled.contains("in the centre of the picture"))
        XCTAssertTrue(styled.contains("matching the surrounding scene's light and perspective"))
    }

    func testRemoveIgnoresUserTextAndUsesFillPrompt() throws {
        let styled = try ProfilePreset.styledPrompt("a dog", profile: .photo, task: .remove)
        XCTAssertFalse(styled.contains("a dog"))
        XCTAssertTrue(styled.hasPrefix("empty background that continues the surrounding scene seamlessly"))
    }

    func testRemoveWithATargetAsksToRemoveIt() throws {
        let styled = try ProfilePreset.styledPrompt("ignored", profile: .photo, task: .remove, removeTarget: "  bench \n")
        XCTAssertEqual(styled, "remove the bench")
    }

    func testRemoveTargetIsCutToAHundredCharacters() throws {
        let styled = try ProfilePreset.styledPrompt("", profile: .photo, task: .remove,
                                                    removeTarget: String(repeating: "b", count: 150))
        XCTAssertEqual(styled, "remove the " + String(repeating: "b", count: 100))
    }

    func testEmptyRemoveTargetUsesTheFillPrompt() throws {
        let fill = try ProfilePreset.styledPrompt("", profile: .photo, task: .remove)
        XCTAssertEqual(try ProfilePreset.styledPrompt("", profile: .photo, task: .remove, removeTarget: "  "), fill)
        XCTAssertEqual(try ProfilePreset.styledPrompt("", profile: .photo, task: .remove, removeTarget: nil), fill)
    }

    func testRemoveTargetOnlyCountsForRemove() throws {
        let plain = try ProfilePreset.styledPrompt("a boat", profile: .photo, task: .replace)
        XCTAssertEqual(try ProfilePreset.styledPrompt("a boat", profile: .photo, task: .replace, removeTarget: "bench"), plain)
    }

    func testEveryProfileHasItsOwnStyle() throws {
        let styled = try Profile.allCases.map { try ProfilePreset.styledPrompt("a fox", profile: $0, task: .create) }
        XCTAssertEqual(Set(styled).count, Profile.allCases.count)
    }

    func testTooLong() {
        XCTAssertThrowsError(try ProfilePreset.styledPrompt(String(repeating: "a", count: 2001), profile: .art, task: .create)) {
            XCTAssertEqual($0 as? PromptError, .tooLong(max: 2000)) }
        XCTAssertNoThrow(try ProfilePreset.styledPrompt(String(repeating: "a", count: 2000), profile: .art, task: .create))
    }

    func testDisplayNames() {
        XCTAssertEqual(Profile.allCases.map(\.displayName), ["Photo", "Cartoon", "Manga/Anime", "Art", "Text"])
    }

    func testRemoveUsesReplaceWork() {
        XCTAssertEqual(ImageTask.create.workKind, .create)
        XCTAssertEqual(ImageTask.replace.workKind, .replace)
        XCTAssertEqual(ImageTask.remove.workKind, .replace)
        XCTAssertEqual(ImageTask.instruct.workKind, .instruct)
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
}
