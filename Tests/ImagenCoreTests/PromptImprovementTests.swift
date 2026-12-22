import XCTest
@testable import ImagenCore

/// ✨ Improve prompt: the system prompt the text encoder gets, the cleaning of its output, and its memory peaks.
final class PromptImprovementTests: XCTestCase {
    func testTheSystemPromptCarriesEveryRuleForEveryStyle() {
        let rules = [
            "in English", "only what can be seen", "no sounds", "smells", "Keep the user's subject",
            "count", "colours", "quotation marks", "exactly", "lighting", "composition",
            "Do not add any written text", "unless the user asked", "return it unchanged", "one paragraph",
            "Output only the rewritten prompt", "Do not name real people",
        ]
        for style in Style.allCases {
            let prompt = PromptImprovement.systemPrompt(for: style)
            for rule in rules {
                XCTAssertTrue(prompt.contains(rule), "\(style): missing \"\(rule)\"")
            }
            // Uncensored styles go by a fixed "Adult …" name there (`testTheAdultInstructionsKeepEveryoneAnAdult`).
            XCTAssertTrue(prompt.contains(style.isAdult ? PromptImprovement.adultName(style) : style.displayName),
                          "\(style) names its style")
        }
    }

    func testTheSystemPromptDependsOnTheStylesFamily() {
        let photo = PromptImprovement.systemPrompt(for: .standard)
        let art = PromptImprovement.systemPrompt(for: .mangaAnime)
        let text = PromptImprovement.systemPrompt(for: .poster)
        XCTAssertTrue(photo.contains("photograph"))
        XCTAssertFalse(art.contains("realistic photograph"))
        XCTAssertTrue(art.contains("illustration"))
        XCTAssertTrue(text.contains("lettering"))
        XCTAssertNotEqual(photo, art)
        XCTAssertNotEqual(art, text)
        // Photo styles differ only in the style's name; art styles also give their look's words.
        XCTAssertEqual(PromptImprovement.systemPrompt(for: .portrait).replacingOccurrences(of: "Portrait", with: "Standard"),
                       photo)
        XCTAssertTrue(art.contains("clean line art, cel shading"))
    }

    func testTheSystemPromptNamesNoArtistStudioOrBrand() {
        // The same list and whole-word matching as the style presets (`StylesTests`): only the user may name such things.
        for style in Style.allCases {
            let words = StylesTests.words(PromptImprovement.systemPrompt(for: style))
            for name in StylesTests.bannedNames {
                let banned = StylesTests.words(name)
                let found = words.indices.contains { start in
                    start + banned.count <= words.count && Array(words[start..<start + banned.count]) == banned
                }
                XCTAssertFalse(found, "\(style) names \(name)")
            }
        }
    }

    func testCleaningDropsTheEmptyThinkingBlockAndJoinsLines() {
        XCTAssertEqual(PromptImprovement.cleaned("<think>\n\n</think>\n\nA black dog\nin a park.  "), "A black dog in a park.")
        XCTAssertEqual(PromptImprovement.cleaned("  A black dog.\n\nSoft light.\n"), "A black dog. Soft light.")
        XCTAssertEqual(PromptImprovement.cleaned("<think>still thinking"), "", "an unfinished block shows nothing yet")
        XCTAssertEqual(PromptImprovement.cleaned("<thi"), "", "a tag still arriving shows nothing yet")
        XCTAssertEqual(PromptImprovement.cleaned("A sign that says \"Open late\""), "A sign that says \"Open late\"")
        XCTAssertEqual(PromptImprovement.cleaned(""), "")
    }

    func testTheBundledCatalogMeasuresImproveForEveryVariant() throws {
        // The highest measured (post-M1 spike Part 2 and the R2 GPU check): the 4-bit encoder alone 4.25 GB, the 8-bit
        // one 6.60 GB (q8 and bf16 share it).
        let expected: [String: Int64] = [
            "flux2-klein-4b-q4": 4_249_258_456, "flux2-klein-4b-q8": 6_603_935_728, "flux2-klein-4b-bf16": 6_603_935_728,
        ]
        for (id, bytes) in expected {
            let variant = try XCTUnwrap(ModelCatalog.bundled.variant(id: id))
            XCTAssertEqual(variant.peak(kind: .improve, side: PromptImprovement.side), bytes, id)
        }
        for tier in MemoryTier.allCases where tier != .unsupported {
            for style in Style.allCases {
                XCTAssertEqual(WorkSizes.maxSide(tier: tier, kind: .improve, style: style), PromptImprovement.side)
            }
        }
    }

    func testImproveIsTheOnlyKindMeasuredWithoutASide() throws {
        func catalog(kind: String, side: Int) throws -> ModelCatalog {
            let component: [String: Any] = [
                "id": "c", "role": "transformer", "repo": "org/repo", "revision": String(repeating: "a", count: 40),
                "installPath": "models/c",
                "files": [["path": "w", "size": 10, "sha256": String(repeating: "b", count: 64)]],
            ]
            let variant: [String: Any] = [
                "id": "v", "displayName": "v", "quantization": "q4", "licence": "Apache-2.0",
                "licenceURL": "https://example.com/LICENSE", "componentIDs": ["c"],
                "peaks": [["kind": kind, "side": side, "bytes": 1000]], "defaultSteps": 4, "tasks": ["create"],
            ]
            return try ModelCatalog.decode(JSONSerialization.data(withJSONObject: ["components": [component],
                                                                                    "variants": [variant]]))
        }
        XCTAssertNoThrow(try catalog(kind: "improve", side: 0))
        XCTAssertThrowsError(try catalog(kind: "improve", side: 1024))
        XCTAssertThrowsError(try catalog(kind: "create", side: 0))
    }
}
