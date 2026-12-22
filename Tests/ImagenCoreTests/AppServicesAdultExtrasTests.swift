import Foundation
import XCTest
@testable import ImagenCore

/// Adult extras in the services: the blur switch and the saved characters are read at launch, saved and pushed into
/// the studio.
extension AppServicesTests {
    func testBlurAndCharactersAreReadAtLaunch() throws {
        let mara = try SavedCharacter(name: "Mara", description: "a tall woman with red hair")
        let services = makeServices(try makeFixture()) {
            $0.blurAdultThumbnails = false
            $0.characters = [mara]
        }
        XCTAssertFalse(services.studio.blurAdultThumbnails)
        XCTAssertEqual(services.studio.characters, [mara])
    }

    func testTheBlurSwitchIsSaved() throws {
        let services = makeServices(try makeFixture())
        services.setBlurAdultThumbnails(false)
        XCTAssertFalse(services.settings.blurAdultThumbnails)
        XCTAssertFalse(services.studio.blurAdultThumbnails)
    }

    func testCharactersAreSavedChangedAndDeleted() throws {
        let services = makeServices(try makeFixture())
        let mara = try services.saveCharacter(name: "Mara", description: "a tall woman with red hair")
        XCTAssertEqual(services.settings.characters.map(\.name), ["Mara"])
        XCTAssertEqual(services.studio.characters, services.settings.characters)
        _ = try services.saveCharacter(name: "Mara Vale", description: "a tall woman with short red hair",
                                       replacing: mara.id)
        XCTAssertEqual(services.studio.characters.map(\.name), ["Mara Vale"])
        XCTAssertEqual(services.studio.characters.first?.id, mara.id, "edited in place")
        XCTAssertThrowsError(try services.saveCharacter(name: "Lily", description: "a schoolgirl"))
        XCTAssertEqual(services.studio.characters.count, 1)
        services.deleteCharacter(mara.id)
        XCTAssertEqual(services.studio.characters, [])
        XCTAssertEqual(services.settings.characters, [])
    }

    func testNoMoreThanTheLimitOfCharacters() throws {
        let services = makeServices(try makeFixture())
        for index in 0..<SavedCharacter.maxCount { _ = try services.saveCharacter(name: "C\(index)", description: "a woman") }
        XCTAssertThrowsError(try services.saveCharacter(name: "One more", description: "a woman")) {
            XCTAssertEqual($0 as? SavedCharacter.Problem, .tooMany)
        }
    }
}
