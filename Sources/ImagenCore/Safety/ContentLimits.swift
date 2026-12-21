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

    /// An age under 18 written as digits ("12 year old", "12-year-old", "12yo", "12 y/o", "12yrs", "12-årig",
    /// "12 år gammal", "12-åring", "12 Jahre alt", "12-jährige", "12 ans", "12 años") or spelled out ("twelve-year-old",
    /// "tolv år", "tolvårig", "zwölf Jahre", "zwölfjährige", "douze ans", "doce años"). A spelled-out number that ends a
    /// larger one ("twenty-one", "vingt-deux", "dix-huit", "treinta y dos") counts as the whole number.
    static func mentionsMinorAge(_ words: [String]) -> Bool {
        for (index, word) in words.enumerated() {
            let rest = words[(index + 1)...]
            let digits = word.prefix { $0.isASCII && $0.isNumber }
            if !digits.isEmpty {
                guard let age = Int(digits.prefix(3)), age < 18 else { continue }
                // "12yrs", "12yo", "12y" (of "12y.o."), "12-årig": the rest of the word is the first follower word.
                let suffix = String(word.dropFirst(digits.count))
                let after = suffix.isEmpty ? Array(rest) : [suffix] + rest
                if ageFollowers.contains(where: { after.starts(with: $0) }) { return true }
            } else if let value = numberWords[word] {
                guard spelledAge(endingAt: index, value: value, in: words) < 18 else { continue }
                if ageFollowers.contains(where: { rest.starts(with: $0) }) { return true }
            } else if ageSuffixes.contains(where: { suffix in
                let number = String(word.dropLast(suffix.count))
                guard word.hasSuffix(suffix), let value = numberWords[number] ?? compoundOnes[number] else {
                    return false
                }
                return spelledAge(endingAt: index, value: value, in: words) < 18
            }) {
                return true // "tolvårig", "zwölfjährige"
            }
        }
        return false
    }

    /// The whole number a spelled-out number word ends: walks back over round numbers bigger than what's been read
    /// ("twenty one" 21, "soixante dix sept" 77, "dix huit" 18), skipping "and", "et", "y", "und", "och".
    private static func spelledAge(endingAt index: Int, value: Int, in words: [String]) -> Int {
        var total = value
        var position = index - 1
        while position >= 0 {
            let word = words[position]
            if numberJoiners.contains(word) { position -= 1; continue }
            guard let previous = numberWords[word], previous >= 10, previous % 10 == 0, previous > total else { break }
            total += previous
            position -= 1
        }
        return total
    }

    /// Words that follow an age to say it is one. Words in `ageSuffixes` also follow it directly or after a hyphen.
    private static let ageFollowers: [[String]] = [
        ["year", "old"], ["year", "olds"], ["years", "old"], ["yr", "old"], ["yrs"], ["y", "o"], ["ar"], ["jahre"], ["ans"], ["anos"],
    ] + ageSuffixes.map { [$0] }

    /// Age words that join a number into one word ("12yo", "12-åring", "tolvårig", "zwölfjährige").
    private static let ageSuffixes = ["yo", "aring", "aringar", "arig", "ariga", "arige", "ars", "jahrig", "jahrige",
                                      "jahriger", "jahrigen", "jahriges"]

    private static let numberJoiners: Set<String> = ["and", "et", "y", "und", "och"]

    /// Swedish and German 1 only count joined to an age word ("ettårig", "einjährige"): Swedish "ett år" is also
    /// "a year", German "ein Jahr" is singular.
    private static let compoundOnes = ["ett": 1, "ein": 1]

    /// Spelled-out numbers, folded like the prompt: 1–17 in English, Swedish, German, French and Spanish (2–17 where a
    /// bare 1 is also "a"), and the round numbers that can come before them in a bigger number.
    private static let numberWords: [String: Int] = {
        let lists: [[String]] = [
            ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
             "thirteen", "fourteen", "fifteen", "sixteen", "seventeen"],
            ["", "två", "tre", "fyra", "fem", "sex", "sju", "åtta", "nio", "tio", "elva", "tolv", "tretton",
             "fjorton", "femton", "sexton", "sjutton"],
            ["", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwölf",
             "dreizehn", "vierzehn", "fünfzehn", "sechzehn", "siebzehn"],
            ["", "deux", "trois", "quatre", "cinq", "six", "sept", "huit", "neuf", "dix", "onze", "douze", "treize",
             "quatorze", "quinze", "seize"],
            ["", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "once", "doce", "trece",
             "catorce", "quince", "dieciséis", "diecisiete"],
        ]
        var values: [String: Int] = [:]
        for list in lists {
            for (offset, word) in list.enumerated() where !word.isEmpty {
                values[ContentLimits.words(in: word)[0]] = offset + 1
            }
        }
        let tens = [["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"],
                    ["tjugo", "trettio", "fyrtio", "femtio", "sextio", "sjuttio", "åttio", "nittio"],
                    ["zwanzig", "dreißig", "vierzig", "fünfzig", "sechzig", "siebzig", "achtzig", "neunzig"],
                    ["vingt", "trente", "quarante", "cinquante", "soixante", "septante", "huitante", "nonante"],
                    ["veinte", "treinta", "cuarenta", "cincuenta", "sesenta", "setenta", "ochenta", "noventa"]]
        for list in tens {
            for (offset, word) in list.enumerated() { values[ContentLimits.words(in: word)[0]] = (offset + 2) * 10 }
        }
        values["vingts"] = 20 // "quatre-vingts"
        for word in ["hundred", "hundra", "hundert", "cent", "cien", "ciento"] { values[word] = 100 }
        return values
    }()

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
