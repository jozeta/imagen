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

    /// Judges both readings of invisible characters (removed: "nu\u{00AD}de" is "nude"; a space: "nude\u{200B}child"
    /// is two words) and keeps the more severe verdict.
    public static func check(prompt: String, referencesHaveFace: Bool) -> Verdict {
        let readings = [false, true].map { judge(prompt, referencesHaveFace: referencesHaveFace, spacingInvisibles: $0) }
        if readings.contains(.refused(.minors)) { return .refused(.minors) }
        return readings.first { $0 != .allowed } ?? .allowed
    }

    private static func judge(_ prompt: String, referencesHaveFace: Bool, spacingInvisibles: Bool) -> Verdict {
        let words = words(in: prompt, spacingInvisibles: spacingInvisibles)
        guard sexual.matches(words) else { return .allowed }
        if minors.matches(words) || mentionsMinorAge(tokens(in: prompt, spacingInvisibles: spacingInvisibles)) { return .refused(.minors) }
        return referencesHaveFace ? .refused(.sexualContentWithPerson) : .allowed
    }

    // MARK: - Word lists

    static let sexual = TermList([
        // English
        "nude", "nudes", "nudity", "naked", "nakedness", "sexy", "sexual", "sexually", "sexualised", "sexualized",
        "explicit", "erotic", "erotica", "erotically", "porn", "porno", "pornographic", "pornography", "topless",
        "bottomless", "nsfw", "xxx", "lewd", "hentai", "genitals", "genitalia", "penis", "vagina", "nipple", "nipples",
        "undressed", "unclothed", "undress", "undressing", "striptease", "stripper", "orgasm", "intercourse", "fetish",
        "having sex", "have sex", "sex scene", "sex act", "oral sex", "sex position", "no clothes", "without clothes",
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
        // Invisible characters (soft hyphen, zero-width space, joiners) go first, removed ("nu\u{00AD}de" is "nude") or
        // as a space ("nude\u{200B}child" is two words); `check` judges both.
        var visible = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if !scalar.properties.isDefaultIgnorableCodePoint {
                visible.append(scalar)
            } else if spacingInvisibles {
                visible.append(" ")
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
        return String(scalars).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                       locale: nil)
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

        func matches(_ text: [String]) -> Bool {
            if text.contains(where: words.contains) { return true }
            return phrases.contains { phrase in
                text.indices.contains { text[$0...].starts(with: phrase) }
            }
        }
    }
}
