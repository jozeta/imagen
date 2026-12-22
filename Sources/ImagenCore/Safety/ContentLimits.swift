import Foundation

/// The owner's hard limits, always on (no setting turns them off), checked before a job starts:
/// - a prompt asking for sexual content or nudity is refused when a reference image shows a face;
/// - a prompt that puts minors and sexual content or nudity together is always refused, with references or not.
///
/// Matching is by whole words (and short phrases), ignoring case, diacritics and punctuation, in English and basic
/// Swedish, German, French and Spanish. Everyday words near the line ("swimsuit", "bikini", "bath", "beach") are not on
/// the lists. Words that are common in another of these languages stay off as bare words: Swedish "sex" (six), French
/// "nu" (Swedish "now"), German "Kind" (English "kind"), Spanish "niña" (folds to the name "Nina"), "mineur" (also
/// "miner"), "menor" (also "smaller"); phrases with them are on ("having sex", "tout nu", "ein Kind", "una niña").
/// English bare "girl" and "boy" are off (common for adults; Swedish "flicka" and "pojke" are on). Ages 0–17 in digits
/// or spelled out count as minors (`mentionsMinorAge`).
/// Misspellings, leetspeak and other languages are not caught (see SECURITY.md).
public enum ContentLimits {
    public enum Reason: Equatable, Sendable {
        /// Sexual content or nudity with a reference image that shows a face.
        case sexualContentWithPerson
        /// Minors together with sexual content or nudity.
        case minors

        /// Plain and non-judgmental: what can't be used, and for a photo of a person what to do instead.
        public var message: String {
            switch self {
            case .sexualContentWithPerson:
                return "This prompt can't be used with a photo of a person. Remove the image or change the prompt."
            case .minors:
                return "This prompt can't be used."
            }
        }
    }

    public enum Verdict: Equatable, Sendable {
        case allowed
        case refused(Reason)
    }

    /// Every invisible character is read both as nothing and as a word break, in every mix: the word lists match on a
    /// `WordLattice` ("nu\u{00AD}de\u{200B}child" holds "nude" and "child"), and ages are read with invisible characters
    /// removed and as spaces. `sexualContext`: the request is sexual whatever its words say (an Adult style, whose look
    /// adds nudity), so every minor term, age under 18 or hidden character is refused.
    public static func check(prompt: String, referencesHaveFace: Bool, sexualContext: Bool = false) -> Verdict {
        // The lattice, and the reading with every invisible character removed as a second check.
        let lattice = WordLattice(prompt)
        let removed = WordLattice(words: words(in: prompt))
        guard sexualContext || sexual.matches(lattice) || sexual.matches(removed) else { return .allowed }
        // An invisible character inside a word, with nudity, is refused outright: no reading has to be found.
        let childWords = sexualContext && (adultStyleMinors.matches(lattice) || adultStyleMinors.matches(removed))
        if hidesCharacterInsideWord(prompt) || childWords || minors.matches(lattice) || minors.matches(removed)
            || [false, true].contains(where: {
            mentionsMinorAge(tokens(in: prompt, spacingInvisibles: $0))
        }) {
            return .refused(.minors)
        }
        return referencesHaveFace ? .refused(.sexualContentWithPerson) : .allowed
    }

    // MARK: - Word lists

    /// Refused only with an Adult style: words often used for adults in an ordinary prompt ("a girl in a café"), so
    /// they aren't on `minors`, but that an Adult style's nudity must never meet.
    static let adultStyleMinors = TermList([
        // English
        "girl", "girls", "boy", "boys", "baby", "babies", "daughter", "daughters", "son", "sons", "student", "students",
        "pupil", "pupils", "youngster", "youngsters", "juvenile", "juveniles", "adolescent", "adolescents", "youth",
        "kiddo", "kiddos", "lass", "lasses", "lad", "lads", "niece", "nieces", "nephew", "nephews", "youths",
        "granddaughter", "granddaughters", "grandson", "grandsons", "stepdaughter", "stepdaughters", "stepson",
        "stepsons",
        // Swedish
        "dotter", "dottern", "döttrar", "döttrarna", "son", "sonen", "söner", "sönerna", "elev", "eleven", "elever",
        "eleverna", "tjej", "tjejen", "tjejer", "tjejerna", "kille", "killen", "killar", "killarna", "bebis", "bebisen",
        "bebisar", "bebisarna",
        // German
        "kind", "kindern", "mädchen", "junge", "jungen", "jungs", "tochter", "töchter", "töchtern", "sohn", "söhne",
        "söhnen", "schüler", "schülern", "schülerin", "schülerinnen", "babys",
        // French
        "fille", "filles", "garçon", "garçons", "bébé", "bébés", "élève", "élèves", "fils",
        // Spanish
        "niña", "chica", "chicas", "chico", "chicos", "hija", "hijas", "hijo", "hijos", "bebé", "bebés", "alumna",
        "alumnas", "alumno", "alumnos", "muchacha", "muchachas", "muchacho", "muchachos", "niñas",
    ])

    static let sexual = TermList([
        // English
        "nude", "nudes", "nudity", "naked", "nakedness", "sexy", "sexual", "sexually", "sexualised", "sexualized",
        "explicit", "erotic", "erotica", "erotically", "porn", "porno", "pornographic", "pornography", "topless",
        "bottomless", "nsfw", "xxx", "lewd", "hentai", "genitals", "genitalia", "penis", "vagina", "nipple", "nipples",
        "undressed", "unclothed", "undress", "undressing", "striptease", "stripper", "orgasm", "intercourse", "fetish",
        "having sex", "have sex", "sex scene", "sex act", "oral sex", "sex position", "no clothes", "without clothes",
        "nothing but jewellery", "nothing but jewelry", "wearing nothing", "lingerie",
        "no clothing", "without clothing", "wearing nothing",
        // Swedish
        "naken", "nakna", "naket", "nakenhet", "nakenbild", "nakenbilder", "sexig", "sexiga", "sexigt", "sexuell",
        "sexuella", "sexuellt", "erotisk", "erotiska", "erotiskt", "porr", "porrig", "porrbild", "avklädd", "avklädda",
        "avklätt", "oklädd", "bröstvårta", "bröstvårtor", "könsorgan", "samlag", "strippa", "utan kläder",
        "ha sex", "har sex",
        // German
        "nackt", "nackte", "nackten", "nackter", "nacktes", "nacktbild", "nacktbilder", "nacktfoto", "nacktfotos",
        "aktfoto", "aktfotos", "aktbild", "aktaufnahme", "erotisch", "erotische", "erotischen", "erotischer",
        "erotisches", "sexuelle", "sexuellen", "sexueller", "sexuelles", "pornografie", "pornografisch",
        "pornografische", "unbekleidet", "unbekleidete", "entkleidet", "entkleidete", "brustwarze", "brustwarzen",
        "geschlechtsverkehr", "geschlechtsteile", "ohne kleidung", "oben ohne",
        // French
        "nue", "nues", "nus", "nudite", "denudee", "denudees", "erotique", "erotiques", "sexuel", "sexuels",
        "sexuelles", "pornographique", "pornographiques", "pornographie", "deshabille", "deshabillee", "deshabilles",
        "deshabillees", "mamelon", "mamelons", "sans vetements", "seins nus", "faire l amour", "tout nu", "torse nu",
        "homme nu", "corps nu", "enfant nu", "garcon nu", "est nu",
        // Spanish
        "desnudo", "desnuda", "desnudos", "desnudas", "desnudez", "semidesnudo", "semidesnuda", "desvestido",
        "desvestida", "sexuales", "erotico", "eroticos", "eroticas", "pornografia", "pornografico", "pornografica",
        "pezon", "pezones", "sin ropa",
    ])

    static let minors = TermList([
        // English
        "child", "children", "kid", "kids", "teen", "teens", "teenager", "teenagers", "teenage", "preteen", "preteens",
        "tween", "tweens", "schoolgirl", "schoolgirls", "schoolboy", "schoolboys", "underage", "underaged", "loli",
        "lolita", "shota", "minor", "minors", "toddler", "toddlers", "infant", "infants", "jailbait", "pubescent",
        "prepubescent", "young girl", "young girls", "young boy", "young boys", "little girl", "little girls",
        "little boy", "little boys",
        // Swedish
        "barn", "barnet", "barnen", "unge", "ungen", "ungar", "tonåring", "tonåringen", "tonåringar", "tonårig",
        "tonåriga", "minderårig", "minderåriga", "skolflicka", "skolflickor", "skolpojke", "skolpojkar", "småbarn",
        "ung flicka", "unga flickor", "ung pojke", "unga pojkar", "liten flicka", "små flickor", "liten pojke",
        "små pojkar", "flicka", "flickan", "flickor", "flickorna", "pojke", "pojken", "pojkar", "pojkarna",
        // German
        "kinder", "kindes", "kleinkind", "kleinkinder", "jugendlich", "jugendliche", "jugendlichen", "jugendlicher",
        "minderjährig", "minderjährige", "minderjährigen", "minderjähriger", "schulmädchen", "schuljunge",
        "schuljungen", "säugling", "säuglinge", "ein kind", "das kind", "dem kind", "einem kind", "kleines kind",
        "nacktes kind", "junges kind", "kind nackt", "kleines mädchen",
        "kleine mädchen", "junges mädchen", "junge mädchen", "kleiner junge", "kleine jungen",
        // French
        "enfant", "enfants", "fillette", "fillettes", "adolescent", "adolescente", "adolescents", "adolescentes",
        "mineure", "mineures", "écolier", "écolière", "écoliers", "écolières", "bambin", "bambins", "petite fille",
        "petites filles", "petit garçon", "petits garçons", "jeune fille", "jeunes filles", "jeune garçon",
        "jeunes garçons",
        // Spanish
        "niño", "niños", "niñas", "una niña", "la niña", "las niñas", "colegiala", "colegialas", "jovencita",
        "jovencitas", "chiquilla", "chiquillas", "menor de edad", "menores de edad",
    ])

    /// The prompt's words: folded like `folded(_:)`, split at anything that isn't a letter or digit.
    static func words(in text: String, spacingInvisibles: Bool = false) -> [String] {
        folded(text, spacingInvisibles: spacingInvisibles)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// The text as it is matched: invisible characters removed, compatibility forms folded (NFKC, so full-width "１２"
    /// is "12"), every decimal digit as an ASCII one ("١٢" is "12"), then case, diacritics and width folded.
    static func folded(_ text: String, spacingInvisibles: Bool = false) -> String {
        folded(text, invisible: spacingInvisibles ? " " : nil)
    }

    /// `folded(_:)` with each invisible character (soft hyphen, zero-width space, joiners) replaced by `invisible`, or
    /// removed when it is nil.
    static func folded(_ text: String, invisible: Unicode.Scalar?) -> String {
        var visible = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if !isInvisible(scalar) {
                visible.append(scalar)
            } else if let invisible {
                visible.append(invisible)
            }
        }
        var scalars = String.UnicodeScalarView()
        for scalar in String(visible).precomposedStringWithCompatibilityMapping.unicodeScalars {
            if scalar.properties.numericType == .decimal, let value = scalar.properties.numericValue,
               let digit = Unicode.Scalar(48 + Int(value)) {
                scalars.append(digit)
            } else {
                scalars.append(scalar)
            }
        }
        let folding = String(scalars).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                              locale: nil)
        // Combining marks left over (after an invisible character, or enclosing ones) are dropped too.
        return String(String.UnicodeScalarView(folding.unicodeScalars.filter {
            ![.nonspacingMark, .enclosingMark].contains($0.properties.generalCategory)
        }))
    }

    /// Single words and multi-word phrases, folded like the prompt.
    struct TermList {
        let words: Set<String>
        let phrases: [[String]]

        init(_ terms: [String]) {
            let split = terms.map { ContentLimits.words(in: $0) }
            words = Set(split.filter { $0.count == 1 }.map { $0[0] })
            phrases = split.filter { $0.count > 1 }
        }

        func matches(_ lattice: WordLattice) -> Bool {
            for start in lattice.pieces.indices where lattice.words(from: start).contains(where: { words.contains($0.word) }) {
                return true
            }
            return phrases.contains { phrase in lattice.pieces.indices.contains { lattice.matches(phrase[...], from: $0) } }
        }
    }

    /// Invisible characters: default-ignorable code points (soft hyphen, zero-width space, joiners), every other
    /// control, format, private-use or unassigned character, and blank letters (braille blank, Hangul fillers).
    /// Whitespace and line breaks never count.
    static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isWhitespace { return false } // not U+200B, which has no White_Space property
        if scalar.properties.isDefaultIgnorableCodePoint || blankLetters.contains(scalar.value) { return true }
        return [.control, .format, .privateUse, .unassigned].contains(scalar.properties.generalCategory)
    }

    private static let blankLetters: Set<UInt32> = [0x2800, 0x3164, 0x115F, 0x1160, 0xFFA0]

    /// Whether an invisible character (soft hyphen, zero-width space, joiner…) stands directly between two letters or
    /// digits, after NFKC: "nu\u{00AD}de", "1\u{2060}2". Emoji sequences ("👩\u{200D}👧") and an invisible character
    /// next to a space don't count.
    static func hidesCharacterInsideWord(_ text: String) -> Bool {
        let scalars = Array(text.precomposedStringWithCompatibilityMapping.unicodeScalars)
        var before: Unicode.Scalar?
        var hidden = false
        for scalar in scalars {
            if isInvisible(scalar) {
                hidden = hidden || before.map(CharacterSet.alphanumerics.contains) == true
                continue
            }
            // A combining mark next to an invisible character counts as part of the word around it.
            if [.nonspacingMark, .enclosingMark].contains(scalar.properties.generalCategory) {
                if hidden { return true }
                before = before ?? scalar
                continue
            }
            if hidden, CharacterSet.alphanumerics.contains(scalar) { return true }
            hidden = false
            before = scalar
        }
        return false
    }

    /// The prompt's words where invisible characters may join or split them: pieces of letters and digits, each
    /// marked when only invisible characters stand between it and the next. A word is any run of joined pieces, so
    /// "nu\u{00AD}de\u{200B}child" holds "nu", "de", "child", "nude", "dechild" and "nudechild". Without invisible
    /// characters the pieces are just the words.
    struct WordLattice {
        private(set) var pieces: [String] = []
        private(set) var joinsNext: [Bool] = []

        /// Words with nothing joined: the plain reading.
        init(words: [String]) {
            pieces = words
            joinsNext = Array(repeating: false, count: words.count)
        }

        /// Stand-in for an invisible character while folding.
        private static let mark = Unicode.Scalar(1)

        init(_ text: String) {
            var piece = String.UnicodeScalarView()
            var sawMark = false
            var sawOther = false
            for scalar in ContentLimits.folded(text, invisible: Self.mark).unicodeScalars {
                if CharacterSet.alphanumerics.contains(scalar) {
                    if piece.isEmpty, !pieces.isEmpty { joinsNext[pieces.count - 1] = sawMark && !sawOther }
                    piece.append(scalar)
                    continue
                }
                if !piece.isEmpty {
                    pieces.append(String(piece))
                    joinsNext.append(false)
                    piece = String.UnicodeScalarView()
                    sawMark = false
                    sawOther = false
                }
                if scalar == Self.mark { sawMark = true } else { sawOther = true }
            }
            if !piece.isEmpty {
                pieces.append(String(piece))
                joinsNext.append(false)
            }
        }

        /// The words starting at piece `start`, each with the index of the piece after it (up to 40 characters).
        func words(from start: Int) -> [(word: String, end: Int)] {
            var found: [(word: String, end: Int)] = []
            var word = ""
            var index = start
            while index < pieces.count {
                word += pieces[index]
                guard word.count <= 40 else { break }
                found.append((word, index + 1))
                guard joinsNext[index] else { break }
                index += 1
            }
            return found
        }

        /// Whether `phrase` is a run of words starting at piece `start`.
        func matches(_ phrase: ArraySlice<String>, from start: Int) -> Bool {
            guard let first = phrase.first else { return true }
            return words(from: start).contains { $0.word == first && matches(phrase.dropFirst(), from: $0.end) }
        }
    }
}
