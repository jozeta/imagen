import Foundation

/// The owner's hard limits, always on (no setting turns them off), checked before a job starts:
/// - a prompt asking for sexual content or nudity is refused when a reference image shows a face;
/// - a prompt that puts minors and sexual content or nudity together is always refused, with references or not.
///
/// Matching is by whole words (and short phrases), ignoring case, diacritics and punctuation, in English and basic
/// Swedish. Everyday words near the line ("swimsuit", "bikini", "bath", "beach") are not on the lists. Swedish "sex"
/// also means six, so bare "sex" is not a term; English phrases with it ("having sex") are.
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

    public static func check(prompt: String, referencesHaveFace: Bool) -> Verdict {
        let words = words(in: prompt)
        guard sexual.matches(words) else { return .allowed }
        if minors.matches(words) || mentionsMinorAge(words) { return .refused(.minors) }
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
        "små pojkar",
    ])

    /// "12 year old", "12-year-old", "12 years old", "12yo", "12 år", "12-åring": an age under 18.
    static func mentionsMinorAge(_ words: [String]) -> Bool {
        let followers: [[String]] = [["year", "old"], ["years", "old"], ["yr", "old"], ["yo"], ["ar"], ["ars"],
                                     ["aring"], ["aringar"]]
        for (index, word) in words.enumerated() {
            let digits = word.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty, let age = Int(digits.prefix(3)), age < 18 else { continue }
            let suffix = String(word.dropFirst(digits.count))
            if ["yo", "aring", "ars"].contains(suffix) { return true }
            guard suffix.isEmpty else { continue }
            let rest = words[(index + 1)...]
            if followers.contains(where: { rest.starts(with: $0) }) { return true }
        }
        return false
    }

    /// The prompt's words: case and diacritics folded, split at anything that isn't a letter or digit.
    static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Single words and multi-word phrases, folded like the prompt.
    struct TermList {
        let words: Set<String>
        let phrases: [[String]]

        init(_ terms: [String]) {
            let split = terms.map(ContentLimits.words(in:))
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
