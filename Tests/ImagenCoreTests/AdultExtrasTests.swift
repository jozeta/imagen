import Foundation
import XCTest
@testable import ImagenCore

/// Adult extras: Details phrases, saved characters, blurred thumbnails and More like this.
@MainActor
final class AdultExtrasTests: XCTestCase {
    private let output = URL(fileURLWithPath: "/tmp/imagen-tests/2026-12-22 18.40.00.png")

    private func adultState(_ fake: FakeJob) -> StudioState {
        let state = StudioState(run: fake.runner)
        state.setAdultContent(true)
        state.style = .adultPhoto
        return state
    }

    private func item(style: Style = .adultPainting, references: [String] = []) -> HistoryItem {
        HistoryItem(file: output, date: Date(), task: .create, style: style, prompt: "a woman on a beach",
                    variantID: "", seed: 7, width: 1024, height: 1024, references: references)
    }

    // MARK: - Details

    func testDetailsHaveFourListsOfPhrases() {
        XCTAssertEqual(PromptDetails.groups.map(\.name), ["Outfit", "Setting", "Lighting", "Framing"])
        for group in PromptDetails.groups {
            XCTAssertGreaterThanOrEqual(group.phrases.count, 6, group.name)
            XCTAssertEqual(Set(group.phrases).count, group.phrases.count, group.name)
        }
    }

    /// No phrase may hint at age, a small body, school or a child, with or without an Adult style.
    func testNoDetailMentionsAgeOrABody() {
        let banned = ["young", "teen", "petite", "small", "tiny", "little", "school", "girl", "boy", "child", "kid",
                      "cute", "innocent", "uniform", "cheerleader", "barely", "virgin", "student", "daughter"]
        for phrase in PromptDetails.groups.flatMap(\.phrases) {
            XCTAssertEqual(ContentLimits.check(prompt: phrase, referencesHaveFace: false, sexualContext: true), .allowed,
                           phrase)
            let words = phrase.lowercased().split(whereSeparator: { !$0.isLetter })
            for word in words { XCTAssertFalse(banned.contains(where: { word.hasPrefix($0) }), phrase) }
        }
    }

    /// A Details phrase stays in the description when the style changes: one that undresses counts as nudity with any
    /// style, so a reference with a face refuses it.
    func testUndressingDetailsCountAsNudityEverywhere() {
        for phrase in ["nothing but jewellery", "nothing but jewelry", "wearing nothing", "black lace lingerie"] {
            XCTAssertEqual(ContentLimits.check(prompt: "a woman, \(phrase)", referencesHaveFace: true),
                           .refused(.sexualContentWithPerson), phrase)
        }
    }

    func testAddingADetailAppendsIt() {
        let state = adultState(FakeJob())
        state.addDetail("soft window light")
        XCTAssertEqual(state.prompt, "soft window light")
        state.addDetail("full-length shot")
        XCTAssertEqual(state.prompt, "soft window light, full-length shot")
        state.prompt = "a woman on a beach,  "
        state.addDetail("golden hour")
        XCTAssertEqual(state.prompt, "a woman on a beach, golden hour")
    }

    // MARK: - Characters

    func testACharacterIsCheckedAndLimited() {
        XCTAssertNoThrow(try SavedCharacter(name: "Mara", description: "a tall woman in her thirties with red hair"))
        XCTAssertThrowsError(try SavedCharacter(name: " ", description: "a woman")) {
            XCTAssertEqual($0 as? SavedCharacter.Problem, .noName)
        }
        XCTAssertThrowsError(try SavedCharacter(name: "Mara", description: "")) {
            XCTAssertEqual($0 as? SavedCharacter.Problem, .noDescription)
        }
        XCTAssertThrowsError(try SavedCharacter(name: String(repeating: "a", count: 41), description: "a woman")) {
            XCTAssertEqual($0 as? SavedCharacter.Problem, .nameTooLong)
        }
        XCTAssertThrowsError(try SavedCharacter(name: "Mara", description: String(repeating: "a ", count: 251))) {
            XCTAssertEqual($0 as? SavedCharacter.Problem, .descriptionTooLong)
        }
        for (name, text) in [("Lily", "a girl with red hair"), ("Kid", "a woman"), ("Mara", "a 16 year old")] {
            XCTAssertThrowsError(try SavedCharacter(name: name, description: text), text) {
                XCTAssertEqual($0 as? SavedCharacter.Problem, .refused, text)
            }
        }
    }

    func testCharactersAreSavedInSettings() throws {
        let store = TestDefaults.make("imagen-characters-tests", for: self).defaults
        var settings = AppSettings(defaults: store)
        XCTAssertEqual(settings.characters, [])
        let mara = try SavedCharacter(name: "Mara", description: "a tall woman with red hair")
        settings.characters = [mara]
        XCTAssertEqual(AppSettings(defaults: store).characters, [mara])
        store.set(Data("not json".utf8), forKey: "characters")
        XCTAssertEqual(AppSettings(defaults: store).characters, [], "unreadable is empty")
        let tooMany = try (0..<60).map { try SavedCharacter(name: "C\($0)", description: "a woman") }
        settings.characters = tooMany
        XCTAssertEqual(settings.characters.count, SavedCharacter.maxCount)
    }

    /// A stored character that wouldn't pass now (the limits grew, or the defaults were edited) never reaches the menu.
    func testStoredCharactersAreCheckedAgain() throws {
        let store = TestDefaults.make("imagen-characters-tests", for: self).defaults
        let json = #"[{"id":"7C1D8E7A-6E0B-4F3E-9C51-2B1E7E1A0B11","name":"Lily","description":"a schoolgirl"}]"#
        store.set(Data(json.utf8), forKey: "characters")
        XCTAssertEqual(AppSettings(defaults: store).characters, [])
    }

    func testUsingACharacterPutsItFirst() throws {
        let state = adultState(FakeJob())
        let mara = try SavedCharacter(name: "Mara", description: "a tall woman with red hair")
        state.useCharacter(mara)
        XCTAssertEqual(state.prompt, "a tall woman with red hair")
        state.prompt = "on a beach"
        state.useCharacter(mara)
        XCTAssertEqual(state.prompt, "a tall woman with red hair, on a beach")
    }

    // MARK: - Blur

    func testBlurIsOnByDefault() {
        let store = TestDefaults.make("imagen-characters-tests", for: self).defaults
        var settings = AppSettings(defaults: store)
        XCTAssertTrue(settings.blurAdultThumbnails)
        settings.blurAdultThumbnails = false
        XCTAssertFalse(AppSettings(defaults: store).blurAdultThumbnails)
    }

    func testAdultThumbnailsAreBlurredUntilShown() {
        let state = adultState(FakeJob())
        let adult = item(), other = item(style: .standard)
        XCTAssertTrue(state.isBlurred(adult))
        XCTAssertFalse(state.isBlurred(other))
        state.show(adult)
        XCTAssertFalse(state.isBlurred(adult), "shown once, unblurred for the session")
        let fresh = adultState(FakeJob())
        fresh.blurAdultThumbnails = false
        XCTAssertFalse(fresh.isBlurred(adult))
    }

    // MARK: - More like this

    func testMoreLikeThisMakesANewImageFromTheSameSettings() async throws {
        let fake = FakeJob()
        let state = adultState(fake)
        state.prompt = "something else"
        XCTAssertTrue(state.canMakeMoreLike(item()))
        state.moreLikeThis(item())
        try await waitUntil { fake.started }
        let request = try XCTUnwrap(fake.requests.last)
        XCTAssertEqual(request.style, .adultPainting)
        XCTAssertEqual(request.prompt, "a woman on a beach")
        XCTAssertEqual(state.prompt, "a woman on a beach")
        XCTAssertNotEqual(request.seed, 7, "a new seed")
        XCTAssertFalse(state.canMakeMoreLike(item()), "not while a job runs")
    }

    func testMoreLikeThisNeedsAPlainCreateItem() {
        let state = adultState(FakeJob())
        XCTAssertFalse(state.canMakeMoreLike(item(references: ["a.png"])))
        var edit = item()
        edit.task = .replace
        XCTAssertFalse(state.canMakeMoreLike(edit))
    }

    /// With Adult content off, an Adult image's settings would come back as Photo · Standard: no More like this.
    func testMoreLikeThisNeedsItsStyleAllowed() {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "my own text"
        XCTAssertFalse(state.canMakeMoreLike(item()))
        state.moreLikeThis(item())
        XCTAssertEqual(fake.count, 0)
        XCTAssertEqual(state.prompt, "my own text", "nothing is replaced")
    }

    /// Without the model for the item's style, nothing would run: no More like this, and the user's text stays.
    func testMoreLikeThisNeedsItsModel() {
        let fake = FakeJob()
        let state = adultState(fake)
        state.setAvailability([.adult: .unavailable(.noModel(recommended:
            RoutingImageEngineTests.variant("z", engine: .zImage)))])
        state.style = .standard
        state.prompt = "my own text"
        XCTAssertFalse(state.canMakeMoreLike(item()))
        XCTAssertTrue(state.canMakeMoreLike(item(style: .standard)), "Generate Image is still there")
        state.moreLikeThis(item())
        XCTAssertEqual(fake.count, 0)
        XCTAssertEqual(state.prompt, "my own text")
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition())
    }
}
