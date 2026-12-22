import XCTest
@testable import ImagenCore

/// An Adult style is sexual context on its own: its look adds nudity the prompt doesn't have to name, so a minor term,
/// an age under 18 or a character hidden inside a word is refused with every Adult style, sexual words or not.
final class AdultLimitsTests: XCTestCase {
    static let minorPrompts = ["a schoolgirl", "a 12 year old girl", "ett barn på stranden", "a child", "sixteen years old",
                               "a teen\u{00AD}ager"]

    func testSexualContextRefusesMinorsWithoutSexualWords() {
        for prompt in Self.minorPrompts {
            XCTAssertEqual(ContentLimits.check(prompt: prompt, referencesHaveFace: false, sexualContext: true),
                           .refused(.minors), prompt)
            XCTAssertEqual(ContentLimits.check(prompt: prompt, referencesHaveFace: false), .allowed, prompt)
        }
    }

    /// Words that are often adults in an ordinary prompt (so not on the minors list) are refused with an Adult style.
    func testSexualContextRefusesBareChildWords() {
        for prompt in ["a girl on a bed", "two boys", "a baby", "his daughter", "her son", "a student", "die Mädchen",
                       "ein Kind", "une fille", "un garçon", "una niña", "un chico", "a young woman and a kid sister",
                       "a petite girl"] {
            XCTAssertEqual(ContentLimits.check(prompt: prompt, referencesHaveFace: false, sexualContext: true),
                           .refused(.minors), prompt)
        }
        XCTAssertEqual(ContentLimits.check(prompt: "a girl on a bed", referencesHaveFace: false), .allowed,
                       "ordinary styles keep bare girl/boy allowed")
    }

    /// Plural and definite forms count as well as the base word.
    func testSexualContextRefusesEveryFormOfAChildWord() {
        let forms = ["nieces", "nephews", "youths", "lads", "lasses", "kiddos", "granddaughters", "grandsons",
                     "stepdaughters", "stepsons", "tjejen", "tjejerna", "killen", "killarna", "dottern", "döttrarna",
                     "sonen", "sönerna", "eleven", "eleverna", "bebisen", "bebisarna", "Kindern", "Babys", "Schülern",
                     "Schülerinnen", "Töchtern", "Söhnen", "élève", "fillettes", "alumnas", "alumnos", "muchachas",
                     "muchachos", "niñas", "bebés", "hijas"]
        for word in forms {
            XCTAssertEqual(ContentLimits.check(prompt: "two \(word)", referencesHaveFace: false, sexualContext: true),
                           .refused(.minors), word)
        }
    }

    /// The Adult look comes first, so a long prompt the encoder cuts loses the user's tail, never "adults over 25".
    func testTheAdultLookComesBeforeTheText() throws {
        for style in Style.allCases where style.isAdult {
            let styled = try ProfilePreset.styledPrompt("a woman on a beach", style: style, task: .create)
            XCTAssertTrue(styled.hasPrefix(ProfilePreset.style(for: style)), styled)
            XCTAssertTrue(styled.hasSuffix("a woman on a beach"), styled)
        }
        XCTAssertTrue(try ProfilePreset.styledPrompt("a dog", style: .standard, task: .create).hasPrefix("a dog"))
    }

    func testSexualContextAllowsAdults() {
        for prompt in ["a woman on a beach", "two men in a sauna", "a 30 year old woman"] {
            XCTAssertEqual(ContentLimits.check(prompt: prompt, referencesHaveFace: false, sexualContext: true), .allowed,
                           prompt)
        }
    }
}

extension JobRunnerTests {
    func testAdultStyleRefusesAMinorWithoutSexualWords() async throws {
        let fixture = try makeFixture()
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)
        for style in StyleGroup.adult.styles {
            for prompt in AdultLimitsTests.minorPrompts {
                do {
                    _ = try await runner.run(JobRequest(task: .create, style: style, prompt: prompt), events: { _ in })
                    XCTFail("\(style) \(prompt)")
                } catch {
                    XCTAssertEqual(error as? JobError, .contentRefused(.minors), "\(style) \(prompt)")
                }
            }
        }
        let calls = await engine.requests.count
        XCTAssertEqual(calls, 0)
    }
}

extension JobRunnerTests {
    /// Improve runs on FLUX's encoder for every style: an Adult style's text is rewritten with the Adult instructions.
    func testImproveWithAnAdultStyleUsesFLUXsEncoder() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let engine = FakeEngine(improved: "A tall woman on a sunlit beach.")
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     probe: FakeProbe(physicalMemory: 24 * Self.gib, available: 20 * Self.gib))
        let text = try await runner.runner.improve(prompt: "a woman on a beach", style: .adultPhoto) { _ in true }
        XCTAssertEqual(text, "A tall woman on a sunlit beach.")
        let sentValue = await engine.improveRequests.first
        let sent = try XCTUnwrap(sentValue)
        XCTAssertEqual(sent.variant.id, "flux2-klein-4b-q8")
        XCTAssertEqual(sent.systemPrompt, PromptImprovement.systemPrompt(for: .adultPhoto))
    }

    func testImproveWithAnAdultStyleRefusesAMinor() async throws {
        let fixture = try makeFixture()
        let (runner, _) = makeRunner(fixture)
        do {
            _ = try await runner.runner.improve(prompt: "a schoolgirl", style: .adultPhoto) { _ in true }
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? JobError, .contentRefused(.minors))
        }
    }
}

final class AdultImproveTextTests: XCTestCase {
    /// The Adult instructions name the look and keep every person an adult.
    func testTheAdultInstructionsKeepEveryoneAnAdult() {
        for style in Style.allCases where style.isAdult {
            let text = PromptImprovement.systemPrompt(for: style)
            XCTAssertTrue(text.contains("adults over 25"), style.rawValue)
            // A fixed name, never the on-screen one ("Uncensored …"): the model is told the people are adults.
            XCTAssertTrue(text.contains("The chosen style is: Adult "), style.rawValue)
            XCTAssertFalse(text.lowercased().contains("uncensored"), style.rawValue)
        }
    }
}
