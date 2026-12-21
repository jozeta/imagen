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
        if minors.matches(words) || mentionsMinorAge(tokens(in: prompt)) { return .refused(.minors) }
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

    /// A prompt word, and whether a mark other than a space or hyphen (a comma, a full stop) comes before it.
    struct Token: Equatable {
        let word: String
        let afterBreak: Bool
    }

    /// The prompt's words folded like `words(in:)`, each marked when punctuation comes before it.
    static func tokens(in text: String) -> [Token] {
        var tokens: [Token] = []
        var word = ""
        var sawBreak = false
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                word.unicodeScalars.append(scalar)
                continue
            }
            if !word.isEmpty {
                tokens.append(Token(word: word, afterBreak: sawBreak))
                word = ""
                sawBreak = false
            }
            if !CharacterSet.whitespacesAndNewlines.contains(scalar), !"-\u{2010}\u{2011}".unicodeScalars.contains(scalar) {
                sawBreak = true
            }
        }
        if !word.isEmpty { tokens.append(Token(word: word, afterBreak: sawBreak)) }
        return tokens
    }

    /// An age under 18 written as digits ("12 year old", "12-year-old", "12yo", "12 y/o", "12yrs", "12-årig",
    /// "12 år", "12-åringen", "12 Jahre", "mit 12 Jahren", "12-jährige", "12 ans", "12 años") or spelled out
    /// ("twelve-year-old", "tolv år", "tolvåringarna", "zwölf Jahre", "zwölfjährige", "douze ans", "doce años").
    /// Fails closed: a spelled-out number is only part of a bigger one when the two really make one number
    /// (`endsAdultNumber`), and a year word after an age counts unless it says how long ago ("12 years ago",
    /// "tolv år sedan", "vor 12 Jahren", "il y a douze ans", "hace doce años").
    static func mentionsMinorAge(_ tokens: [Token]) -> Bool {
        let words = tokens.map(\.word)
        for (index, word) in words.enumerated() {
            let rest = Array(words[(index + 1)...])
            let digits = word.prefix { $0.isASCII && $0.isNumber }
            if !digits.isEmpty {
                guard let age = Int(digits.prefix(3)), age < 18 else { continue }
                // "12yrs", "12yo", "12y" (of "12y.o."), "12-årig": the rest of the word is the first age word.
                let suffix = String(word.dropFirst(digits.count))
                if saysAge(suffix.isEmpty ? rest : [suffix] + rest, numberAt: index, in: words) { return true }
            } else if let value = numberWords[word] {
                guard value < 18, !endsAdultNumber(value, at: index, in: tokens) else { continue }
                if saysAge(rest, numberAt: index, in: words) { return true }
            } else if let value = joinedNumber(in: word), value < 18, !endsAdultNumber(value, at: index, in: tokens) {
                return true // "tolvårig", "tolvåringarna", "zwölfjährige"
            }
        }
        return false
    }

    /// Whether `after` starts with an age word, and it isn't a span of time ago.
    private static func saysAge(_ after: [String], numberAt index: Int, in words: [String]) -> Bool {
        guard let first = after.first else { return false }
        if first == "y" { return after.dropFirst().first == "o" } // "12 y/o", "12 y.o."
        if adjectiveAgeWords.contains(first) || ageStems.contains { first.hasPrefix($0) } { return true }
        let isGermanYear = first.hasPrefix("jahr") && !notYearStems.contains { first.hasPrefix($0) }
        guard yearWords.contains(first) || isGermanYear else { return false }
        // A span of time ago: "12 years ago", "tolv år sedan", "vor 12 Jahren", "hace doce años", "il y a douze ans".
        if let next = after.dropFirst().first, ["ago", "sedan"].contains(next) { return false }
        let before = words[..<index]
        if let previous = before.last, ["vor", "hace"].contains(previous) { return false }
        return !before.suffix(3).elementsEqual(["il", "y", "a"])
    }

    /// A number word joined to an age word ("tolvårig", "tolvåringarna", "zwölfjährigen"): the number's value.
    private static func joinedNumber(in word: String) -> Int? {
        for stem in ageStems {
            guard let range = word.range(of: stem), range.lowerBound > word.startIndex else { continue }
            let number = String(word[..<range.lowerBound])
            if let value = numberWords[number] ?? compoundOnes[number] { return value }
        }
        return nil
    }

    /// Whether the spelled-out number at `index` (1–17) is the end of a bigger one of 18 or more: tens and a unit
    /// ("twenty-one", "seventy seven", "treinta y dos"), a hundred before it, French "dix-huit", "dix-neuf", 60 or 80
    /// and 10–19 ("soixante-douze", "soixante et onze", "quatre-vingt-dix-sept"). Nothing else counts, and nothing
    /// across a comma or full stop: "thirty twelve" and "twenty, one" are still 12 and 1.
    private static func endsAdultNumber(_ value: Int, at index: Int, in tokens: [Token]) -> Bool {
        guard index > 0, !tokens[index].afterBreak else { return false }
        var position = index - 1
        let joiner = numberJoiners.contains(tokens[position].word) ? tokens[position].word : nil
        if joiner != nil {
            guard position > 0, !tokens[position].afterBreak else { return false }
            position -= 1
        }
        let previousWord = tokens[position].word
        guard let previous = numberWords[previousWord] else { return false }
        if previous >= 100 { return joiner == nil || joiner == "and" || joiner == "och" }
        let isTens = previous >= 20 && previous % 10 == 0
        switch joiner {
        case nil:
            if isTens, (1...9).contains(value) { return true }
            return endsFrenchNumber(value, after: position, in: tokens)
        case "y":
            return isTens && (1...9).contains(value) // treinta y dos
        case "et":
            return value == 11 && frenchSixtyOrEighty(at: position, in: tokens) // soixante et onze
        default:
            return false
        }
    }

    /// French numbers past 17 ending in a spelled-out 1–17 with no joiner: "dix-huit", "dix-neuf", 60 or 80 and 10–17
    /// ("soixante-douze"), and 60 or 80, "dix" and a unit ("soixante-dix-sept", "quatre-vingt-dix-neuf").
    private static func endsFrenchNumber(_ value: Int, after position: Int, in tokens: [Token]) -> Bool {
        let previousWord = tokens[position].word
        if previousWord == "dix", (8...9).contains(value) { return true }
        if (10...17).contains(value) { return frenchSixtyOrEighty(at: position, in: tokens) }
        return previousWord == "dix" && position > 0 && !tokens[position].afterBreak
            && frenchSixtyOrEighty(at: position - 1, in: tokens)
    }

    /// "soixante", or "vingt"/"vingts" right after "quatre" (quatre-vingts).
    private static func frenchSixtyOrEighty(at position: Int, in tokens: [Token]) -> Bool {
        let word = tokens[position].word
        if word == "soixante" { return true }
        guard word == "vingt" || word == "vingts", position > 0, !tokens[position].afterBreak else { return false }
        return tokens[position - 1].word == "quatre"
    }

    /// Year words that say an age only together with a number: they can also be a span of time.
    private static let yearWords: Set<String> = ["year", "years", "yr", "yrs", "ar", "ars", "ans", "anos"]

    /// Words that say an age whatever follows: "12yo", "12 year-old", "12 yearold".
    private static let adjectiveAgeWords: Set<String> = ["yo", "yearold", "yearolds"]

    /// Stems of joined age words: Swedish "åring", "årig" (åringen, åringarna, åriga, åriges), German "jährig".
    private static let ageStems = ["aring", "arig", "jahrig"]

    /// German words that start like "Jahr" but aren't years: century, millennium, decade, annual.
    private static let notYearStems = ["jahrhundert", "jahrtausend", "jahrzehnt", "jahrlich", "jahrgang", "jahrestag"]

    private static let numberJoiners: Set<String> = ["and", "och", "et", "y"]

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
