import XCTest
@testable import ImagenCore

/// The Adult section: three styles, shown only while Adult content is on, each preset asking for adults over 25.
final class AdultStylesTests: XCTestCase {
    func testAdultSectionHoldsThreeStyles() {
        XCTAssertEqual(StyleGroup.adult.rawValue, "adult")
        XCTAssertEqual(StyleGroup.adult.displayName, "Uncensored")
        XCTAssertEqual(StyleGroup.adult.styles, [.adultPhoto, .adultPainting, .adultIllustration])
        XCTAssertEqual(StyleGroup.adult.styles.map(\.displayName), ["Uncensored photo", "Uncensored painting", "Uncensored illustration"])
        XCTAssertEqual(Style.adultPhoto.recordedName, "Uncensored photo", "no repeated section name")
        XCTAssertEqual(StyleGroup.adult.styles.map(\.rawValue), ["adultPhoto", "adultPainting", "adultIllustration"])
        XCTAssertEqual(StyleGroup.allCases.last, .adult, "last in the menu")
        XCTAssertEqual(Style.allCases.filter(\.isAdult), StyleGroup.adult.styles)
        XCTAssertFalse(Style.defaultStyle.isAdult)
    }

    func testEveryAdultPresetSaysAdultsOver25() {
        for style in StyleGroup.adult.styles {
            XCTAssertTrue(ProfilePreset.style(for: style).contains("adults over 25"), "\(style)")
        }
    }

    func testAdultSectionIsHiddenWhenOff() {
        XCTAssertEqual(StyleGroup.menuGroups(adultContent: false), StyleGroup.allCases.filter { $0 != .adult })
        XCTAssertEqual(StyleGroup.menuGroups(adultContent: true), StyleGroup.allCases)
    }

    func testAdultStylesNeverCarryLettering() {
        XCTAssertFalse(StyleGroup.adult.styles.contains(where: \.carriesLettering))
    }
}
