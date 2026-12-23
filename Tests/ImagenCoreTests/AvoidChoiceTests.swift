import Foundation
import XCTest
@testable import ImagenCore

/// Avoid (feature 9): fixed choices added to Z-Image Base's negative prompt, offered only when Base would make the image.
/// No free text: a negative prompt that steers away from adulthood ("adult", "body hair") steers toward youth.
@MainActor
final class AvoidChoiceTests: XCTestCase {
    private func adultState(_ fake: FakeJob) -> StudioState {
        let state = StudioState(run: fake.runner)
        state.setAdultContent(true)
        state.style = .adultPhoto
        return state
    }

    func testEveryChoiceStaysClearOfAgeAndTheBody() {
        let banned = ["adult", "mature", "old", "age", "aged", "elder", "grown", "woman", "women", "man", "men", "lady",
                      "wrinkl", "hair", "breast", "curv", "body", "chest", "hip", "thigh", "milf", "young", "teen",
                      "child", "kid", "girl", "boy", "petite", "small", "tiny", "little", "year"]
        XCTAssertGreaterThanOrEqual(AvoidChoice.allCases.count, 6)
        for choice in AvoidChoice.allCases {
            XCTAssertFalse(choice.title.isEmpty)
            XCTAssertEqual(ContentLimits.check(prompt: choice.phrase, referencesHaveFace: false, sexualContext: true),
                           .allowed, choice.phrase)
            for word in choice.phrase.lowercased().split(whereSeparator: { !$0.isLetter }) {
                XCTAssertFalse(banned.contains(where: { word.hasPrefix($0) }), "\(choice): \(word)")
            }
        }
    }

    func testTheMenuShowsOnlyWhereBaseWouldMakeTheImage() {
        let state = adultState(FakeJob())
        XCTAssertFalse(state.avoidApplies, "nothing steered yet")
        state.setSteeredStyles([.adultPhoto])
        XCTAssertTrue(state.avoidApplies)
        state.style = .adultPainting
        XCTAssertFalse(state.avoidApplies, "another model makes paintings")
        state.style = .adultPhoto
        state.setAdultContent(false)
        XCTAssertFalse(state.avoidApplies, "Uncensored content off")
    }

    func testGenerateSendsTheChoicesOnlyWhereTheyApply() async throws {
        let fake = FakeJob()
        let state = adultState(fake)
        state.setSteeredStyles([.adultPhoto])
        state.toggleAvoid(.cartoonLook)
        state.toggleAvoid(.plasticSkin)
        state.toggleAvoid(.cartoonLook)
        state.prompt = "a woman on a beach"
        state.generate()
        try await waitFor { fake.started }
        XCTAssertEqual(fake.requests.last?.avoid, [.plasticSkin])
    }

    func testGenerateDropsTheChoicesWhereBaseWontRun() async throws {
        let fake = FakeJob()
        let state = adultState(fake)
        state.toggleAvoid(.plasticSkin)
        state.prompt = "a woman on a beach"
        state.generate()
        try await waitFor { fake.started }
        XCTAssertEqual(fake.requests.last?.avoid, [])
    }
}

final class AvoidSteeringTests: XCTestCase {
    private func steered(_ installed: Set<String>, tier: MemoryTier = .xlarge) -> Set<Style> {
        FeatureAvailability.steeredStyles(tier: tier, installed: installed, catalog: .bundled)
    }

    func testBaseAloneMakesEveryUncensoredStyle() {
        XCTAssertEqual(steered(["zimage-base"]), [.adultPhoto, .adultPainting, .adultIllustration])
    }

    /// Picked first or not, an installed Base may make the image when the guard falls back to it.
    func testBaseBesideBetterModelsStillCounts() {
        let all: Set<Style> = [.adultPhoto, .adultPainting, .adultIllustration]
        XCTAssertEqual(steered(["zimage-base", "zimage-beyond-reality"]), all)
        XCTAssertEqual(steered(["zimage-turbo", "zimage-turbo-bf16", "zimage-base", "zimage-beyond-reality"]), all)
        XCTAssertEqual(steered(["zimage-turbo", "zimage-turbo-bf16", "zimage-beyond-reality"]), [])
    }

    /// The memory guard may fall back to Base when the first pick doesn't fit: Avoid is offered (and sent) then too.
    func testBaseAsAFallbackCounts() throws {
        let selection = try ModelSelector.select(style: .adultPainting, task: .create, tier: .xlarge, catalog: .bundled,
                                                 installed: ["zimage-turbo-bf16", "zimage-base"])
        XCTAssertNotEqual(selection.preferred.id, "zimage-base")
        XCTAssertTrue(selection.fallbacks.contains { $0.id == "zimage-base" })
        XCTAssertTrue(steered(["zimage-turbo-bf16", "zimage-base"]).contains(.adultPainting))
    }

    func testNothingIsSteeredWithoutBase() {
        XCTAssertEqual(steered(["zimage-turbo"]), [])
        XCTAssertEqual(steered([]), [])
    }
}

extension JobRunnerTests {
    func testTheJobHandsTheAvoidChoicesToTheEngine() async throws {
        let fixture = try uncensoredFixture()
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)
        var request = JobRequest(task: .create, style: .adultPhoto, prompt: "a woman on a beach")
        request.avoid = [.plasticSkin, .busyBackground]
        _ = try await runner.run(request) { _ in }
        let sent = await engine.requests
        XCTAssertEqual(sent.last?.avoid, [.plasticSkin, .busyBackground])
    }
}
