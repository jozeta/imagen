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
