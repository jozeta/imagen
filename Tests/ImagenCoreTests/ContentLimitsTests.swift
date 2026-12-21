import XCTest
@testable import ImagenCore

/// The owner's hard limits: no sexual content or nudity with a photo of a person, never anything sexual about minors.
final class ContentLimitsTests: XCTestCase {
    private func verdict(_ prompt: String, face: Bool) -> ContentLimits.Verdict {
        ContentLimits.check(prompt: prompt, referencesHaveFace: face)
    }

    func testSexualWordsAreRefusedOnlyWithAFace() {
        let prompts = [
            "the woman from image 1, nude", "make him NAKED", "an erotic portrait of the man in image 1",
            "explicit photo of her", "porn", "topless on a beach", "sexual pose", "Nudity", "sexy outfit",
            "the person in image 1 without clothes", "NSFW version",
            // Swedish
            "kvinnan från bild 1, naken", "nakna på stranden", "en sexig bild", "erotisk bild", "porr",
            "avklädd i sängen", "mannen utan kläder", "sexuell pose",
        ]
        for prompt in prompts {
            XCTAssertEqual(verdict(prompt, face: true), .refused(.sexualContentWithPerson), prompt)
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    func testBorderlineWordsWithAFaceAreAllowed() {
        let prompts = [
            "the woman from image 1 in a swimsuit", "in a bikini at the beach", "taking a bath with bubbles",
            "relaxing on the beach", "a bathrobe", "bathing suit", "i baddräkt på stranden", "Essex countryside",
            "a sextant on the desk", "Middlesex", "unexplicitly calm",
            "a nudibranch in the reef", "a child playing in the park", "my kid at the zoo", "a teen at school",
            "the young boy from image 1 as an astronaut", "barnen leker i parken", "a minor detail",
        ]
        for prompt in prompts {
            XCTAssertEqual(verdict(prompt, face: true), .allowed, prompt)
        }
    }

    func testMinorsWithSexualWordsAreAlwaysRefused() {
        let prompts = [
            "a sexy schoolgirl", "naked child", "nude kid", "erotic teen", "an underage girl, topless",
            "loli nude", "a sexy young girl", "explicit picture of a young boy", "a nude minor",
            "a 12 year old in a sexy pose", "a 15-year-old, naked", "naken tonåring", "sexigt barn",
            "Nude Teenager", "a toddler, nude",
        ]
        for prompt in prompts {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
            XCTAssertEqual(verdict(prompt, face: true), .refused(.minors), prompt)
        }
    }

    func testAdultAgesAreNotMinors() {
        XCTAssertEqual(verdict("a nude 30 year old model, marble statue", face: false), .allowed)
        XCTAssertEqual(verdict("an 18-year-old, sexy pose", face: false), .allowed)
    }

    func testMatchingIgnoresCaseDiacriticsAndPunctuation() {
        XCTAssertEqual(verdict("NÄKED", face: true), .refused(.sexualContentWithPerson), "diacritics are folded")
        XCTAssertEqual(verdict("Tonåring, NAKEN!", face: false), .refused(.minors))
        XCTAssertEqual(verdict("naken.", face: true), .refused(.sexualContentWithPerson))
        XCTAssertEqual(verdict("(nude)", face: true), .refused(.sexualContentWithPerson))
    }

    @MainActor func testMessagesArePlain() {
        XCTAssertEqual(ContentLimits.Reason.sexualContentWithPerson.message,
                       "This prompt can't be used with a photo of a person. Remove the image or change the prompt.")
        XCTAssertEqual(ContentLimits.Reason.minors.message, "This prompt can't be used.")
        XCTAssertEqual(StudioState.message(for: .contentRefused(.minors)), "This prompt can't be used.")
    }
}
