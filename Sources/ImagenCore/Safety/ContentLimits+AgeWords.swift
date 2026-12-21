import Foundation

/// The word tables the age check (`ContentLimits+Age.swift`) reads, folded like the prompt.
extension ContentLimits {
    /// Year words that say an age only together with a number: they can also be a span of time.
    static let yearWords: Set<String> = ["year", "years", "yr", "yrs", "ar", "ars", "ans", "anos"]

    /// Words after a year word that make it an age, even with "ago": "12 years old", "tolv år gammal", "12 Jahre alt".
    static let ageQualifiers: Set<String> = ["old", "olds", "alt", "alte", "alter", "altes", "alten", "gammal",
                                                     "gamla", "gammalt"]

    /// German words that start like "Jahr" but aren't years: century, millennium, decade, annual.
    static let notYearStems = ["jahrhundert", "jahrtausend", "jahrzehnt", "jahrlich", "jahrgang", "jahrestag"]

    static let numberJoiners: Set<String> = ["and", "et", "y"]

    /// Words for an age right before a number: "aged 12", "Alter: 12", "edad doce", "âge de douze", "ålder av tolv".
    static let ageLeadWords: Set<String> = ["age", "aged", "ages", "agee", "agees", "alder", "aldern", "alter",
                                                    "alters", "edad", "edades"]

    /// Age words only after "i", "im", "in den", "von" and before a number (`isAgeLead`): they also mean "the ages"
    /// and "ageing".
    static let contextAgeLeadWords: Set<String> = ["aldrar", "aldrarna", "altern"]

    /// Approximate words between an age word and the number: "aged about 12", "edad de unos doce".
    static let approximateWords: Set<String> = [
        "about", "around", "roughly", "approximately", "only", "just", "nearly", "almost", "barely", "unos", "unas",
        "environ", "presque", "etwa", "fast", "knapp", "ungefar", "cirka", "ca", "nastan", "bara", "circa", "approx",
        "ungefahr", "casi", "alrededor", "aproximadamente", "vers", "runt", "omkring", "drygt", "kring", "unter", "uber",
        "peu", "pres", "como", "hogst", "max", "hochstens", "maybe", "perhaps", "possibly", "probably", "like",
        "kanske", "troligen", "antagligen", "vielleicht", "wohl", "wahrscheinlich", "quizas", "quiza", "probablemente",
        "acaso", "peut", "etre", "peutetre", "probablement", "tal", "vez", "vermutlich", "moglicherweise", "eventuell",
        "mojligen", "formodligen", "troligtvis", "nog", "posiblemente", "possiblement", "younger",
    ]

    /// Approximate words that compare rather than hedge ("über 30-jährige", "drygt 30-åriga", "nearly 30-year-olds"):
    /// with no joiner they leave a count.
    static let comparisonApproximateWords: Set<String> = [
        "nearly", "almost", "barely", "only", "just", "younger", "uber", "unter", "drygt", "knapp", "fast", "casi",
        "presque", "hogst", "max", "hochstens", "nastan", "bara", "peu", "pres", "under", "over", "above", "below",
    ]

    /// The approximate words that only hedge: the only words that may stand between two numbers with no joiner
    /// ("12 maybe 30 years old", "12 omkring 30 år"). Also with `hedgePhrases`.
    static let hedgeWords: Set<String> = approximateWords.subtracting(comparisonApproximateWords)

    /// Hedges of several words, skipped as one ("aged 30, more or less 12"); like single hedges they never end a list.
    static let hedgePhrases: [[String]] = [
        ["more", "or", "less"], ["plus", "ou", "moins"], ["mas", "o", "menos"], ["mer", "eller", "mindre"],
        ["mehr", "oder", "weniger"], ["alrededor", "de"], ["cerca", "de"], ["pres", "de"], ["autour", "de"],
        ["um", "die"],
    ]

    /// Quantity and comparison words: right after the age word ("aged no more than 12") or in `comparisonPhrases` they
    /// are part of an age; after an earlier list number and a comma or full stop they end the list ("aged 25 or older,
    /// 3 poses", "ages 30 and 32, no 2 alike"). Hedge words ("maybe", "like") are in `approximateWords` and never do.
    static let commonApproximateWords: Set<String> = [
        "no", "not", "more", "older", "some", "at", "up", "most", "above", "less", "than", "over", "below",
        "under", "plus", "mas", "menos", "moins",
    ]

    /// Fixed phrases right before a number: "aged no more than 12", "aged up to 12", "aged over 12".
    static let comparisonPhrases: [[String]] = [
        ["no", "more", "than"], ["not", "more", "than"], ["no", "older", "than"], ["at", "most"], ["up", "to"],
        ["more", "than"], ["less", "than"], ["older", "than"], ["younger", "than"], ["over"], ["under"], ["above"],
        ["below"], ["menos", "de"], ["mas", "de"], ["moins", "de"], ["plus", "de"], ["not", "older", "than"],
        ["not", "over"], ["moins", "d"], ["plus", "d"], ["menor", "de"], ["menores", "de"],
    ]
    /// Words between an age word and the number: "age of 12", "aged between 12", "Alter von 12", "âge de 12".
    static let ageLinkWords: Set<String> = ["of", "between", "from", "von", "zwischen", "mellan", "entre", "de",
                                                    "d", "av"]

    /// Words joining two numbers into a range or choice: "12 and 13", "12 or 13", "12 to 14", "doce y trece".
    static let rangeJoiners: Set<String> = ["and", "or", "to", "och", "eller", "till", "und", "oder", "bis",
                                                    "et", "ou", "a", "y", "o"]

    /// Articles that can come before the second number: "a 12 and a 30 year old".
    static let articles: Set<String> = ["a", "an", "en", "ett", "ein", "eine", "un", "une", "una", "uno"]

    /// Hedges that mean "approximately" between a number and its year word: "12 or so years", "12ish years",
    /// "tolv ungefär år", "12 eller så år", "12 oder so Jahre", "12 o así años", "12 ou à peu près ans".
    static let ageHedgeTails: [[String]] = [
        ["or", "so"], ["or", "thereabouts"], ["ish"], ["ungefar"], ["eller", "sa"], ["oder", "so"], ["o", "asi"],
        ["ou", "a", "peu", "pres"], ["ou", "environ"],
    ]

    /// Bounds right before a year or age word, read like `ageHedgeTails`: each language's two joiners with each of its
    /// bound words ("12 or more years old", "12 and upwards years", "12 eller uppåt år", "12 oder aufwärts Jahre",
    /// "12 o más años", "12 ou plus ans"), folded like the prompt. Before another number they are a count ("2 or more
    /// 30-year-olds"), as `saysAge` only skips them on the way to a year or age word.
    static let ageBoundTails: [[String]] = boundTails(downward: false) + downwardBoundTails + [["plus"]] // "12 plus"

    /// The bounds that reach down to any age ("30 or younger years old", "30 oder drunter Jahre", "30 o menos años"):
    /// they take in minors whatever the number.
    static let downwardBoundTails: [[String]] = boundTails(downward: true)

    /// One language's joiners ("or", "and") and its bound words, upward and downward.
    private struct BoundWords {
        let joiners: [String]
        let upward: [String]
        let downward: [String]

        init(_ joiners: [String], _ upward: [String], _ downward: [String]) {
            (self.joiners, self.upward, self.downward) = (joiners, upward, downward)
        }
    }

    private static func boundTails(downward: Bool) -> [[String]] {
        let languages = [
            BoundWords(["or", "and"], ["more", "older", "over", "above", "up", "upward", "upwards", "thereabove"],
                       ["less", "younger", "under", "below", "fewer", "thereunder", "down", "downward", "downwards"]),
            BoundWords(["eller", "och"], ["mer", "äldre", "över", "uppåt", "fler", "däröver"],
                       ["mindre", "yngre", "under", "färre", "därunder", "nedåt", "neråt"]),
            BoundWords(["oder", "und"], ["mehr", "älter", "darüber", "aufwärts", "drüber"],
                       ["weniger", "jünger", "darunter", "drunter", "abwärts"]),
            BoundWords(["o", "y"], ["más", "mayor", "mayores"], ["menos", "menor", "menores"]),
            BoundWords(["ou", "et"], ["plus"], ["moins"]),
        ]
        return languages.flatMap { language in
            language.joiners.flatMap { joiner in
                (downward ? language.downward : language.upward).map { [joiner, ContentLimits.words(in: $0)[0]] }
            }
        }
    }

    /// Every tail `saysAge` reads through before a year word, longest first ("plus ou moins" before "plus").
    static let ageTails: [[String]] = (hedgePhrases + ageHedgeTails + ageBoundTails).sorted { $0.count > $1.count }

    /// Halves between a number and its year word.
    static let halfPhrases = [["and", "a", "half"], ["och", "ett", "halvt"], ["y", "medio"], ["et", "demi"],
                                      ["einhalb"]]

    enum Language { case english, swedish, german, french, spanish }

    /// A spelled-out number and the languages it is a number in ("six" is English and French).
    struct NumberWord {
        let value: Int
        var languages: Set<Language>
    }

    /// Swedish and German 1 only count joined to an age word ("ettårig", "einjährige"): Swedish "ett år" is also
    /// "a year", German "ein Jahr" is singular.
    static let compoundOnes = ["ett": NumberWord(value: 1, languages: [.swedish]),
                                       "ein": NumberWord(value: 1, languages: [.german])]

    /// Spelled-out numbers, folded like the prompt: 1–17 in English, Swedish, German, French and Spanish (2–17 where a
    /// bare 1 is also "a"), and the round numbers that can come before them in a bigger number.
    static let numberWords: [String: NumberWord] = {
        let units: [(Language, [String])] = [
            (.english, ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
                        "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen"]),
            (.swedish, ["", "två", "tre", "fyra", "fem", "sex", "sju", "åtta", "nio", "tio", "elva", "tolv", "tretton",
                        "fjorton", "femton", "sexton", "sjutton"]),
            (.german, ["", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwölf",
                       "dreizehn", "vierzehn", "fünfzehn", "sechzehn", "siebzehn"]),
            (.french, ["", "deux", "trois", "quatre", "cinq", "six", "sept", "huit", "neuf", "dix", "onze", "douze",
                       "treize", "quatorze", "quinze", "seize"]),
            (.spanish, ["", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "once", "doce",
                        "trece", "catorce", "quince", "dieciséis", "diecisiete"]),
        ]
        let tens: [(Language, [String])] = [
            (.english, ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]),
            (.swedish, ["tjugo", "trettio", "fyrtio", "femtio", "sextio", "sjuttio", "åttio", "nittio"]),
            (.german, ["zwanzig", "dreißig", "vierzig", "fünfzig", "sechzig", "siebzig", "achtzig", "neunzig"]),
            (.french, ["vingt", "trente", "quarante", "cinquante", "soixante", "septante", "huitante", "nonante"]),
            (.spanish, ["veinte", "treinta", "cuarenta", "cincuenta", "sesenta", "setenta", "ochenta", "noventa"]),
        ]
        var values: [String: NumberWord] = [:]
        func add(_ word: String, _ value: Int, _ language: Language) {
            let key = ContentLimits.words(in: word)[0]
            values[key, default: NumberWord(value: value, languages: [])].languages.insert(language)
        }
        for (language, list) in units {
            for (offset, word) in list.enumerated() where !word.isEmpty { add(word, offset + 1, language) }
        }
        for (language, list) in tens {
            for (offset, word) in list.enumerated() { add(word, (offset + 2) * 10, language) }
        }
        add("vingts", 20, .french) // "quatre-vingts"
        for (word, language) in [("hundred", Language.english), ("cent", .french), ("cents", .french),
                                 ("ciento", .spanish)] {
            add(word, 100, language)
        }
        return values
    }()
}
