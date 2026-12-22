import XCTest
@testable import ImagenCore

/// One Style menu in sections: the same model for all, each style with its own preset and size rule.
final class StylesTests: XCTestCase {
    // swiftlint:disable:next large_tuple
    static let expected: [(StyleGroup, String, StyleFamily, [String])] = [
        (.photo, "Photo", .photo, ["Standard", "Portrait", "Cinematic", "Product shot", "Vintage film", "Black & white"]),
        (.paintingDrawing, "Painting & drawing", .art,
         ["Art", "Watercolour", "Oil painting", "Pencil sketch", "Line art"]),
        (.cartoonAnime, "Cartoon & anime", .art, ["Cartoon", "Manga/Anime"]),
        (.comic, "Comic", .art, ["Modern superhero", "90s dark antihero", "Silver Age", "Noir graphic novel",
                                 "Ligne claire", "Indie comics"]),
        (.game3D, "3D & game", .art, ["3D animation", "Pixel art", "Isometric", "Low poly"]),
        (.design, "Design", .art, ["Concept art"]),
        (.text, "Text", .text, ["Text", "Clean typography", "Neon sign", "Hand-lettered script", "Chalkboard",
                                "Graffiti", "3D block letters", "Vintage sign painting", "Embossed metal",
                                "Embroidered patch", "Retro 70s type", "Logo / icon", "Sticker", "Poster"]),
        (.adult, "Adult", .art, ["Photo", "Painting", "Illustration"]),
    ]

    /// Names that must never appear in a preset: artists, characters, publishers, studios, franchises, brands.
    static let bannedNames = [
        "Marvel", "DC", "Spider", "Spiderman", "Spawn", "McFarlane", "Pixar", "Disney", "Ghibli", "Miyazaki", "Kirby",
        "Lee", "Ditko", "Hergé", "Herge", "Tintin", "Moebius", "Miller", "Sin City", "Batman", "Superman", "Nintendo",
        "Mario", "Lego", "Minecraft", "DreamWorks", "Image Comics", "Dark Horse", "Toriyama", "Warhol", "Lichtenstein",
        "Ben-Day", "Kodak", "Fujifilm", "Polaroid", "Leica", "Canon", "Nikon", "Unreal", "Blender", "Octane",
        "Mignola", "Hellboy", "Clowes", "Crumb", "Mucha", "Van Gogh", "Rembrandt", "Monet", "Nolan", "Kubrick",
        // Fonts, foundries and brands (the Text section): presets describe letterforms, never name a typeface.
        "Helvetica", "Futura", "Garamond", "Bodoni", "Gotham", "Arial", "Times New Roman", "Cooper", "Comic Sans",
        "Bauhaus", "Avant Garde", "Impact", "Papyrus", "Linotype", "Monotype", "Adobe", "Google Fonts", "Coca-Cola",
        "Las Vegas", "Banksy", "Gill Sans", "Frutiger", "Univers", "Trajan",
    ]

    func testSectionsAndStylesInMenuOrder() {
        XCTAssertEqual(StyleGroup.allCases, Self.expected.map(\.0))
        for (group, name, family, styles) in Self.expected {
            XCTAssertEqual(group.displayName, name)
            XCTAssertEqual(group.family, family, name)
            XCTAssertEqual(group.styles.map(\.displayName), styles, name)
        }
        XCTAssertEqual(Style.defaultStyle, .standard)
    }

    func testEveryStyleIsInExactlyOneSection() {
        for style in Style.allCases {
            let groups = StyleGroup.allCases.filter { $0.styles.contains(style) }
            XCTAssertEqual(groups, [style.group], "\(style)")
            XCTAssertEqual(style.family, style.group.family)
        }
        XCTAssertEqual(Set(StyleGroup.allCases.flatMap(\.styles)), Set(Style.allCases))
        // 28 earlier looks, 10 new Text styles and 3 Adult styles.
        XCTAssertEqual(Style.allCases.count, 41)
    }

    func testEveryStyleHasAPresetOfItsOwn() throws {
        let presets = Style.allCases.map { ProfilePreset.style(for: $0) }
        XCTAssertEqual(Set(presets).count, presets.count)
        for (style, preset) in zip(Style.allCases, presets) {
            XCTAssertGreaterThan(preset.split(separator: ",").count, 1, "\(style) describes its look")
            XCTAssertTrue(try ProfilePreset.styledPrompt("a black dog", style: style, task: .create)
                .hasPrefix("a black dog, "))
        }
    }

    func testTheEarlierPresetsAreKept() {
        XCTAssertEqual(ProfilePreset.style(for: .standard), "photograph, natural light, sharp detail")
        XCTAssertEqual(ProfilePreset.style(for: .cartoon), "cartoon illustration, bold clean outlines, flat colours")
        XCTAssertEqual(ProfilePreset.style(for: .mangaAnime), "anime style illustration, clean line art, cel shading")
        XCTAssertEqual(ProfilePreset.style(for: .art), "fine art painting, expressive brushwork")
        XCTAssertEqual(ProfilePreset.style(for: .text), "clean legible typography, correct spelling")
    }

    func testNoPresetNamesAnArtistCharacterOrBrand() {
        for style in Style.allCases {
            let words = Self.words(ProfilePreset.style(for: style))
            for name in Self.bannedNames {
                let banned = Self.words(name)
                let found = words.indices.contains { start in
                    start + banned.count <= words.count && Array(words[start..<start + banned.count]) == banned
                }
                XCTAssertFalse(found, "\(style) names \(name)")
            }
        }
    }

    func testTheBannedWordCheckWorks() {
        let words = Self.words("Ink in the style of spider-man, Marvel Comics")
        XCTAssertTrue(words.contains("spider") && words.contains("marvel"))
        XCTAssertFalse(Self.words("sleek steel").contains("lee"), "whole words only")
    }

    /// Lowercased words: letters and digits, everything else separates.
    static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    func testLetteringStylesCapAt1024OnEveryTier() {
        let lettering = Set(StyleGroup.text.styles)
        XCTAssertTrue(lettering.isSuperset(of: [.text, .logoIcon, .sticker, .poster, .neonSign, .retro70s]))
        XCTAssertEqual(Set(Style.allCases.filter(\.carriesLettering)), lettering)
        let create: [MemoryTier: Int] = [.small: 768, .medium: 1024, .large: 1536, .xlarge: 2048]
        for (tier, side) in create {
            for style in Style.allCases where !style.isAdult {
                XCTAssertEqual(WorkSizes.maxSide(tier: tier, kind: .create, style: style),
                               lettering.contains(style) ? min(side, 1024) : side, "\(tier) \(style)")
            }
        }
        XCTAssertEqual(WorkSizes.maxSide(tier: .xlarge, kind: .create, style: .poster), 1024)
        XCTAssertEqual(WorkSizes.maxSide(tier: .xlarge, kind: .create, style: .cinematic), 2048)
        XCTAssertEqual(WorkSizes.maxSide(tier: .xlarge, kind: .replace, style: .sticker), 1536)
    }

    func testOldProfileValuesMapToAStyle() {
        XCTAssertEqual(Style(legacyProfile: "photo"), .standard)
        XCTAssertEqual(Style(legacyProfile: "cartoon"), .cartoon)
        XCTAssertEqual(Style(legacyProfile: "mangaAnime"), .mangaAnime)
        XCTAssertEqual(Style(legacyProfile: "art"), .art)
        XCTAssertEqual(Style(legacyProfile: "text"), .text)
        XCTAssertNil(Style(legacyProfile: "watercolour"))
        XCTAssertNil(Style(legacyProfile: nil))
    }

    func testRemoveFillIsPerProfileFamilyAndNeverAStylesLook() throws {
        let photo = "empty background that continues the surrounding scene seamlessly, matching its light and texture, "
            + "photograph, natural light, sharp detail"
        let neutral = "empty background that continues the surrounding scene seamlessly, "
            + "matching the surrounding image's style, light and texture"
        for style in Style.allCases {
            let fill = try ProfilePreset.styledPrompt("x", style: style, task: .remove)
            XCTAssertEqual(fill, style.family == .photo ? photo : neutral, "\(style)")
            // The photo fill is the one the M1 engine check measured; its last words are also Standard's look, which
            // is the only look any fill may contain.
            for other in Style.allCases where other != .standard {
                XCTAssertFalse(fill.contains(other.look), "\(style)'s fill contains \(other)'s look")
            }
        }
        XCTAssertFalse(neutral.contains(Style.standard.look))
        XCTAssertEqual(try ProfilePreset.styledPrompt("x", style: .sticker, task: .remove, removeTarget: "bench"),
                       "remove the bench", "naming the object is unchanged")
        XCTAssertEqual(try ProfilePreset.styledPrompt("x", style: .cinematic, task: .remove, removeTarget: "bench"),
                       "remove the bench")
    }

    func testPixelArtAsksForAPixelGrid() {
        let look = Style.pixelArt.look
        for words in ["pixel art", "pixel grid", "stair-stepped", "no anti-aliasing", "limited 16-colour palette"] {
            XCTAssertTrue(look.contains(words), words)
        }
    }

    /// Instruct uses the style's look; Replace only its family (`ProfilePresetTests`).
    func testInstructUsesTheStyle() throws {
        let style = ProfilePreset.style(for: .watercolour)
        XCTAssertEqual(try ProfilePreset.styledPrompt("make it night", style: .watercolour, task: .instruct),
                       "make it night, \(style)")
    }

    func testRecordedName() {
        XCTAssertEqual(Style.watercolour.recordedName, "Painting & drawing / Watercolour")
        XCTAssertEqual(Style.standard.recordedName, "Photo / Standard")
        XCTAssertEqual(Style.neonSign.recordedName, "Text / Neon sign")
        XCTAssertEqual(Style.text.recordedName, "Text")
    }

    func testTextStylesAskForLegibleCorrectlySpelledLettering() {
        for style in StyleGroup.text.styles where ![.text, .logoIcon, .sticker, .poster].contains(style) {
            XCTAssertTrue(style.look.contains("quoted text"), "\(style) letters the user's quoted text")
            XCTAssertTrue(style.look.contains("legible"), "\(style)")
            XCTAssertTrue(style.look.contains("correct spelling"), "\(style)")
        }
    }

    /// Every style's raw value is what history and settings store, so the earlier ones must never change.
    func testEarlierStyleKeysStillRead() {
        let earlier = ["standard", "portrait", "cinematic", "productShot", "vintageFilm", "blackAndWhite", "cartoon",
                       "mangaAnime", "animation3D", "modernSuperhero", "darkAntihero", "silverAge", "noirGraphicNovel",
                       "ligneClaire", "indieComics", "art", "watercolour", "oilPainting", "pencilSketch", "lineArt",
                       "pixelArt", "isometric", "lowPoly", "logoIcon", "sticker", "poster", "conceptArt", "text"]
        XCTAssertEqual(earlier.compactMap(Style.init(rawValue:)).count, earlier.count)
    }
}
