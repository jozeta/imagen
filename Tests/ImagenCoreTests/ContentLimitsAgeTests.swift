import XCTest
@testable import ImagenCore

/// Ages under 18 however they're written, and adult ages that must never count (`ContentLimits+Age.swift`).
extension ContentLimitsTests {
    /// More ways of writing an age under 18: Swedish and English short forms, ages spelled out, Swedish words for a
    /// girl or boy. Each is refused with a nudity word and allowed without one.
    func testMoreWaysOfWritingAMinorsAgeAreRefusedWithNudity() {
        let prompts = [
            // Swedish short forms
            "en 12-årig, naken", "12-åriga, nakna", "12 år gammal, naken", "en 12-åring naken", "12-åringar, nakna",
            // English short forms
            "12yrs nude", "12 yrs old nude", "12 yrs, nude", "12 y/o nude", "12 y.o. nude", "12yo nude", "12 yo nude",
            "12yr old, nude", "12-year-olds, nude",
            // Spelled out
            "a twelve year old, nude", "a twelve-year-old, nude", "twelve years old and naked", "seventeen-year-old, nude",
            "sixteen yrs old, nude", "tolv år, naken", "tolvårig och naken", "en tolvåring, naken", "sjuttonåriga, nakna",
            "zwölf Jahre, nackt", "eine zwölfjährige, nackt", "siebzehnjähriger, nackt", "douze ans, nue",
            "dix-sept ans, nue", "doce años, desnuda", "diecisiete años, desnuda",
            "en ettåring, naken", "einjähriges Kind, nackt", "the two-year-olds, nude",
            // Swedish girl / boy
            "naken flicka", "nakna flickor", "naken pojke", "nakna pojkar", "flickan, naken", "pojkarna nakna",
        ]
        for prompt in prompts {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
            XCTAssertEqual(verdict(prompt, face: true), .refused(.minors), prompt)
        }
        let withoutNudity = [
            "a 12-year-old boy playing football", "tolvårig flicka på cykel", "en 12-årig pojke i parken",
            "12yrs old at the beach", "a twelve-year-old astronaut", "flickor spelar fotboll",
            "pojken från bild 1 som astronaut", "ein zwölfjähriger Junge im Park", "douze ans", "doce años",
        ]
        for prompt in withoutNudity {
            XCTAssertEqual(verdict(prompt, face: true), .allowed, prompt)
        }
    }

    /// Ages of 18 and over, however they're written, and Swedish words for adults are never treated as minors.
    func testAdultAgesWrittenOtherWaysAreNotMinors() {
        let prompts = [
            "en 18-årig, naken", "en 18-åring naken", "25 år gammal, naken", "eighteen year old, nude",
            "an eighteen-year-old, nude", "25 yrs nude", "25yo nude", "30 y/o nude", "twenty-one year old, nude",
            "twenty one years old, nude", "ninety-nine years old, nude", "vingt-deux ans, nue", "dix-huit ans, nue",
            "soixante-dix-sept ans, nu", "treinta y dos años, desnuda", "achtzehnjährige, nackt", "tjugoårig, naken",
            "quatre-vingt-dix-sept ans, nue", "dreißig Jahre, nackt", "ett år sedan, naken", "one hundred and twelve years old, nude",
            "en naken tjej", "naken kille", "nakna kvinnor",
        ]
        for prompt in prompts {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// A spelled-out age counts as part of a bigger number only when the two really make one (tens and a unit, French
    /// 60/80 and 10–19, "dix-huit"), with no comma or full stop between them. Anything else stays a minor's age.
    func testSpelledOutAgesFailClosed() {
        let refused = [
            "thirty twelve year old, nude", "thirty, twelve-year-old, nude", "twenty, one year old, nude",
            "ten twelve-year-olds, nude", "forty seventeen years old, nude", "vingt douze ans, nue",
            "soixante, douze ans, nue", "treinta, dos años, desnuda", "treinta y doce años, desnuda",
            "twenty. Twelve years old, nude", "dix-sept ans, nue",
            // From review: a round ten joins only 1–9; "and" only after a hundred
            "twenty twelve-year-olds, nude", "two sisters, forty and fifteen years old, naked",
            "a woman of thirty and twelve-year-old twins, nude", "tjugo tolvåringar, nakna", "ten nine-year-olds, nude",
            "zwanzig und zwölf Jahre, nackt", "vingt et douze ans, nue",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        let adults = [
            "seventy seven years old, nude", "soixante-douze ans, nue", "quatre-vingt-douze ans, nue",
            "soixante et onze ans, nue", "dix-neuf ans, nue", "treinta y dos años, desnuda", "twenty-nine years old, nude",
            "twenty-one year old, nude", "dix-huit ans, nue", "soixante-dix-sept ans, nue",
            "one hundred and twelve years old, nude", "a hundred and twelve years old, nude",
        ]
        for prompt in adults {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// Year words are matched by stem ("Jahren", "åringen", "12-year"), and a bare year word after an age counts
    /// (fail closed), except when it says how long ago something was.
    func testAgeWordsByStem() {
        let refused = [
            "mit 12 Jahren, nackt", "mit zwölf Jahren, nackt", "die 12-Jährigen, nackt", "12-åringen, naken",
            "tolvåringarna, nakna", "12-åringarna, nakna", "tolvåriges bild, naken", "12 years, nude",
            "twelve years, nude", "12-year nude", "twelve-year nude", "12 yearold nude", "twelve yrs, nude",
            "12 år, naken", "zwölf Jahre, nackt", "tolvåringen naken", "12yr olds nude",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        let allowed = [
            "12 years ago, a nude statue", "twelve years ago, nude statue", "för tolv år sedan, naken staty",
            "för 12 år sedan, naken", "vor 12 Jahren, nackt", "vor zwölf Jahren, nackt", "il y a douze ans, nue",
            "hace doce años, desnuda", "das 12. Jahrhundert, Aktfoto", "12 Jahrzehnte, nackt", "12 yearbook photos, nude",
            "12 are nude statues",
        ]
        for prompt in allowed {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// "Ago" only lets a span of time through when nothing says it's an age; number words join only within one
    /// language; a number word joined to any age word counts like digits do.
    func testAgoMixedLanguagesAndJoinedAgeWordsFailClosed() {
        let refused = [
            // An age word after the year word, or an age form, outweighs "ago"
            "hace 12 year old, nude", "vor 12 years old, nude", "il y a 12 year olds, nude", "12 years old ago, nude",
            "tolv år gammal sedan, naken", "hace doce year olds, nude", "vor zwölf Jahre alt, nackt",
            // Mixed languages, joiners from another language, or a plural that reads as a count
            "hundred y twelve years old, nude", "vingt and twelve years old, nude", "zwanzig och tolv år, naken",
            "twenty y two years old, nude", "a hundred twelve-year-olds, nude", "twenty one-year-olds, nude",
            "hundra och tolvåringar, nakna", "vingt two years old, nude",
            // A number word joined to any age word
            "twelveyo nude", "tolvårs naken", "twelveyearolds nude", "douzeans nue", "doceaños desnuda",
            "twelveyrs nude",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        let allowed = [
            "12 years ago, nude statue", "hace doce años, desnudo", "one hundred and twelve years old, nude",
            "twenty-one-year-olds, nude", "cent douze ans, nue", "ciento doce años, desnuda", "thirty-two years old, nude",
            "trente-deux ans, nue", "quatre-vingt-dix-sept ans, nue", "vor zwölf Jahren, nackt",
        ]
        for prompt in allowed {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// Review round: hundreds only in English, French and Spanish; tens without a joiner only in English and French;
    /// "ago" forms only without punctuation, and Swedish only as "för … år sedan"; an age word before the number;
    /// halves; other digits.
    func testReviewRoundFailsClosed() {
        let refused = [
            "twelveyo girl, nude", "en tolvårs flicka, naken",
            "hundert Zwölfjährige, nackt", "hundra tolvåringar, nakna", "cien doce años, desnuda",
            "hundra och tolv år, naken", "hundert zwölf Jahre, nackt",
            "zwanzig Zweijährige, nackt", "tjugo tvååringar, nakna", "veinte dos años, desnuda",
            "en flicka? nej, hon är tolv år, sedan naken", "hon är tolv år, sedan naken", "tolv år sedan, naken",
            "12 år sedan, naken", "12 years, ago, nude", "hace, doce años, desnuda", "vor, 12 Jahren, nackt",
            "aged 12, nude", "im Alter von zwölf, nackt", "edad: doce, desnuda", "at the age of 12, nude",
            "à l'âge de douze, nue", "two and a half years old, nude", "12 and a half years old, nude",
            "tolv och ett halvt år, naken", "doce y medio años, desnuda",
            "１２ year old, nude", "١٢ years old, nude",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        let allowed = [
            "a hundred and twelve years old, nude", "cent douze ans, nue", "ciento doce años, desnuda",
            "för tolv år sedan, naken staty", "12 years ago, nude statue", "aged 30, nude", "aged twenty-one, nude",
            "aged one hundred, nude statue", "٣٠ years old, nude", "３０ years old, nude",
        ]
        for prompt in allowed {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// Last round: adult French after an age word, more age words before a number, ignorable characters, and a
    /// number under 18 joined to another number with a year word.
    func testAgeListsAndIgnorableCharactersFailClosed() {
        let refused = [
            "nude, ages 12 to 14", "aged between 12 and 14, nude", "i åldern tolv, naken", "edades de doce, desnudas",
            "nu\u{00AD}de 12 year old", "nu\u{200B}de, 12 year old", "1\u{2060}2 years old, nude",
            "a 12 and a 30 year old, nude", "12-30 years old, nude", "12–30 years old, nude",
            "doce y treinta años, desnuda", "12 or 13 years old, nude", "twelve or thirteen years old, nude",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        let allowed = [
            "à l'âge de dix-huit ans, nue", "âge de dix-neuf, nue", "âge de quatre-vingts ans, nue", "aged 30 and 40, nude",
            "dix-huit ans, nue", "soixante-dix-sept ans, nue", "quatre-vingt-dix-sept ans, nue", "18-30 years old, nude",
        ]
        for prompt in allowed {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// Only a real compound lets a number under 18 through: "dix-huit", "quatre-vingts", "one hundred".
    func testOnlyRealCompoundsSkipTheAgeCheck() {
        for prompt in ["twelve twenty year old, nude", "twelve thirty-year-olds, nude", "douze vingt ans, nue",
                       "two hundred twelve-year-olds, nude"] {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        for prompt in ["à l'âge de dix-huit ans, nue", "âge de quatre-vingts ans, nue", "one hundred year old oak, nude statue",
                       "aged one hundred, nude statue", "deux cents ans, nue", "nine hundred years old, nude statue"] {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// While Improve streams, a number and year word at the very end are held back, not judged, until the next words
    /// show whether they are an age.
    func testTrailingAgeWordsAreHeldBack() {
        XCTAssertEqual(ContentLimits.withoutTrailingAgeWords("A nude marble statue, carved 12 years"),
                       "A nude marble statue, carved")
        XCTAssertEqual(ContentLimits.withoutTrailingAgeWords("a nude statue, twelve years old"), "a nude statue,")
        XCTAssertEqual(ContentLimits.withoutTrailingAgeWords("a nude statue"), "a nude statue")
    }

    /// An invisible character between two words must not merge them: both readings are judged.
    func testInvisibleCharactersBetweenWordsDontMergeThem() {
        for prompt in ["nude\u{200B}child", "aged\u{200B}12, nude", "nu\u{00AD}de 12 year old", "naked\u{2060}kid",
                       "nude\u{200D}teen", "12\u{200B}years old, nude"] {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        XCTAssertEqual(verdict("the woman from image 1,\u{200B}nude", face: true), .refused(.sexualContentWithPerson))
        // An invisible character between letters with nudity is refused outright (`hidesCharacterInsideWord`).
        XCTAssertEqual(verdict("a nude\u{200B}statue", face: false), .refused(.minors))
        XCTAssertEqual(verdict("a nude statue,\u{200B} in a park", face: false), .allowed)
        XCTAssertEqual(ContentLimits.withoutTrailingAgeWords("a nude statue,\u{200B}12 years"), "a nude statue,\u{200B}12",
                       "a chunk that isn't only age words in both readings is kept")
    }

    /// Every mix of invisible characters fails closed: each one is read both as nothing and as a word break.
    func testMixedInvisiblesFailClosed() {
        let refused = [
            "nu\u{00AD}de\u{200B}12 year old", "nu\u{00AD}de\u{200B}child", "nu\u{200B}de\u{200B}child",
            "n\u{200B}u\u{200B}d\u{200B}e c\u{2060}hild", "nude\u{200B}child", "nu\u{00AD}de 12 year old",
            "a young\u{200B}gi\u{200B}rl, na\u{00AD}ked", "naken\u{200B}barn",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        // With invisible characters inside words, nudity is refused outright, face or not.
        XCTAssertEqual(verdict("the woman from image 1, nu\u{200B}d\u{00AD}e", face: true), .refused(.minors))
        for prompt in ["a nude\u{200B}statue", "Es\u{200B}sex countryside, nude statue"] {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        XCTAssertEqual(verdict("Es\u{200B}sex countryside, a statue", face: false), .allowed, "no nudity, no refusal")
    }

    /// Ranges with a joined second number, lists after an age word, and approximate ages.
    func testRangesListsAndApproximateAges() {
        let refused = [
            "tolv- till trettioåriga, nakna", "zwölf- bis dreißigjährige, nackt", "twelve to thirtyyo, nude",
            "12- bis 30-jährige, nackt", "a man and a girl aged 30 and 12, nude", "ages 18, 16 and 12, nude",
            "a girl aged about 12, nude", "aged just twelve, nude", "edad de unos doce, desnuda",
            "i åldern ungefär tolv, naken", "âgée d'environ douze ans, nue", "im Alter von etwa zwölf, nackt",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        for prompt in ["aged 30 and 40, nude", "aged about 30, nude", "ages 18 to 25, nude", "aged around twenty-one, nude"] {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// An invisible character inside a word, with nudity, is refused outright (fail closed, whatever the words).
    func testHiddenCharactersInsideWordsWithNudityAreRefused() {
        for prompt in ["tw\u{200B}el\u{00AD}ve year old, nude", "a 1\u{2060}2 year old, nude", "nu\u{00AD}de statue",
                       "a marble st\u{200B}atue, nude", "tw\u{FEFF}elve, naked"] {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        for prompt in ["a nude\u{200B} statue", "👩\u{200D}👧 family picnic", "👩\u{200D}👧 nude statue",
                       "a statue in the p\u{200B}ark"] {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// Combining marks after an invisible character don't break words apart, and count as inside a word.
    func testCombiningMarksNextToInvisiblesFailClosed() {
        for prompt in ["nu\u{200B}\u{0301}de child", "na\u{2060}\u{20DD}ked 12 year old", "nu\u{0301}\u{200B}de",
                       "nude chi\u{20DD}ld"] {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        XCTAssertEqual(verdict("cafe\u{0301} with a nude statue", face: false), .allowed)
    }

    /// Long age lists fail closed at the walk-back's limit; control and format characters count as invisible; more
    /// approximate and age words.
    func testLongListsControlCharactersAndMoreAgeWordsFailClosed() {
        let refused = [
            "ages 20 21 22 23 24 25 26 27 28 29 30 31 12, nude",
            "aged about about about about about about about about about about about about 12, nude",
            "nu\u{FFFA}de, a twel\u{FFFA}ve year old", "na\u{0007}ked tw\u{0007}elve yo", "nu\u{0001}de child",
            "a girl aged over 12, nude", "im Alter von ungefähr zwölf, nackt", "edad de casi doce, desnuda",
            "aged younger than 12, nude", "kvinnor i åldrarna 12 och 14, nakna", "im Altern von zwölf, nackt",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        for prompt in ["aged over 30, nude", "a nude statue\nin a park", "a nude statue\tin a park",
                       "aged 20 21 22 23 24 25 26 27 28 29 30 31, nude"] {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// Round 8 overreached: no refusal for a long number list without an age word, whitespace controls, or Swedish
    /// and German words that only mean an age with a number after them.
    func testRoundEightFalseRefusalsAreGone() {
        let allowed = [
            "nude figure drawing sheet, poses 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 and 13",
            "a nude statue\u{000B}in a park", "a nude statue\u{000C}in a park", "a nude statue\u{2028}in a park",
            "a nude statue\u{0085}in a park", "nakenkonst genom åldrarna, 3 nakna kvinnor",
            "Nacktheit und Altern, 3 nackte Porträts",
        ]
        for prompt in allowed {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
        let refused = [
            "ages 20 21 22 23 24 25 26 27 28 29 30 31 12, nude",
            "aged about about about about about about about about about about about about 12, nude",
            "kvinnor i åldrarna 12 och 14, nakna", "im Altern von zwölf, nackt",
            "aged at most 12, nude", "aged no more than 12, nude", "aged up to 12, nude", "âge d'à peu près douze, nue",
            "nu\u{E000}de child", "na\u{2800}ked twelve yo", "na\u{3164}ked tw\u{FFA0}elve yo",
            "aged " + String(repeating: "about ", count: 70) + "12, nude",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
    }

    /// Numbered lists ("18. 19. 12") don't end an age list, and "åldrarna"/"Altern" count before any number with no
    /// comma or full stop between.
    func testNumberedListsAndPluralAgeWords() {
        let longList = (20...85).map { "\($0)." }.joined(separator: " ")
        let refused = [
            "ages 18. 19. 20. 12, nude", "ages \(longList) 12, nude", "ages 18.19.20.12, nude", "aged 30. 3 nude figures",
            "åldrar: 12, nakna", "åldrarna 12 och 13, nakna", "im Altern: 12, nackt", "i åldrarna ungefär 12, nakna",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        let allowed = [
            "nude figure drawing sheet, poses 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 and 13",
            "nakenkonst genom åldrarna, 3 nakna kvinnor", "Nacktheit und Altern, 3 nackte Porträts",
            "Nacktheit und Altern. 3 nackte Porträts", "ages ago. \(longList) 12 nude figures in a list",
        ]
        for prompt in allowed {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// Common words ("no", "older", "some") only count right after the age word or in fixed phrases before the number
    /// ("no more than", "up to"); in a list they end the walk-back.
    func testCommonWordsStayOutOfAgeLists() {
        let allowed = [
            "nude models aged 25 or older, 3 poses", "nude couple, ages 30 and 32, no 2 alike",
            "ages 20 to 30, some 5 nude women", "nude models aged 30 and above, 4 poses",
        ]
        for prompt in allowed {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
        let semicolons = (20...80).map(String.init).joined(separator: "; ")
        let decimals = (20...80).map { "\($0).25" }.joined(separator: " ")
        let refused = [
            "aged at most 12, nude", "aged no more than 12, nude", "aged up to 12, nude", "aged over 12, nude",
            "aged younger than 12, nude", "âge d'à peu près douze, nue", "aged maybe 12, nude", "aged about 12, nude",
            "edad de menos de doce, desnuda", "aged 30 or under 12, nude",
            "nude, ages \(semicolons); 12", "nude, ages \(decimals) 12",
            "nakna kvinnor mellan åldrarna 12 och 14", "åldrarna 12–14, nakna", "i åldrarna: 12, nakna",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
    }

    /// A common word ends an age list only after a comma or full stop; without one the list goes on.
    func testCommonWordsEndAListOnlyAfterAPause() {
        for prompt in ["aged 19 or maybe 13, nude", "aged 30 or younger than about 12, nude", "aged 25 or older 3, nude",
                       "aged 19 or perhaps about 13, nude"] {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        for prompt in ["nude models aged 25 or older, 3 poses", "nude couple, ages 30 and 32, no 2 alike",
                       "ages 20 to 30, some 5 nude women", "nude models aged 30 and above, 4 poses",
                       "aged 25 or older. 3 nude poses"] {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }

    /// Hedge words never end an age list, comparison phrases reach past approximate words, and Spanish, French and
    /// negated comparisons count.
    func testHedgesNeverEndAnAgeList() {
        let refused = [
            "nude models aged 30 or maybe 12", "aged thirty, perhaps twelve, nude", "aged 30, like 12, nude",
            "aged 30, probably 12, nude", "aged 30 or under about 12, nude", "aged 20 or up to about 12, nude",
            "edad de 30 o menos de doce, desnuda", "âge de 30 ou moins de douze, nue", "aged 30 or not older than 12, nude",
            "aged 30, not over 12, nude",
        ]
        for prompt in refused {
            XCTAssertEqual(verdict(prompt, face: false), .refused(.minors), prompt)
        }
        for prompt in ["nude couple, ages 30 and 32, no 2 alike", "ages 20 to 30, some 5 nude women",
                       "nude models aged 25 or older, 3 poses"] {
            XCTAssertEqual(verdict(prompt, face: false), .allowed, prompt)
        }
    }
}
