import Foundation

/// Ages under 18, written in digits or spelled out, for the minors limit in `ContentLimits.check`.
extension ContentLimits {
    /// A prompt word, whether a mark other than a space or hyphen (a comma, a full stop) comes before it, and whether
    /// a space does.
    struct Token: Equatable {
        let word: String
        let afterBreak: Bool
        var afterSpace = false
        /// A sentence end (".", "!", "?", ";") comes before it.
        var afterStop = false
        /// A comma or sentence end comes before it (a colon doesn't count).
        var afterPause = false
    }

    /// The prompt's words folded like `words(in:)`, each marked with what comes before it.
    static func tokens(in text: String, spacingInvisibles: Bool = false) -> [Token] {
        var tokens: [Token] = []
        var word = ""
        var sawBreak = false
        var sawSpace = false
        var sawStop = false
        var sawPause = false
        for scalar in folded(text, spacingInvisibles: spacingInvisibles).unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                word.unicodeScalars.append(scalar)
                continue
            }
            if !word.isEmpty {
                tokens.append(Token(word: word, afterBreak: sawBreak, afterSpace: sawSpace, afterStop: sawStop,
                                    afterPause: sawPause))
                word = ""
                sawBreak = false
                sawSpace = false
                sawStop = false
                sawPause = false
            }
            if ".!?;".unicodeScalars.contains(scalar) { sawStop = true }
            if ",.!?;".unicodeScalars.contains(scalar) { sawPause = true }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                sawSpace = true
            } else if !"-\u{2010}\u{2011}".unicodeScalars.contains(scalar) {
                sawBreak = true
            }
        }
        if !word.isEmpty {
            tokens.append(Token(word: word, afterBreak: sawBreak, afterSpace: sawSpace, afterStop: sawStop,
                                afterPause: sawPause))
        }
        return tokens
    }

    /// An age under 18 written as digits ("12 year old", "12-year-old", "12yo", "12 y/o", "12yrs", "12-årig",
    /// "12 år", "12-åringen", "12 Jahre", "mit 12 Jahren", "12-jährige", "12 ans", "12 años") or spelled out
    /// ("twelve-year-old", "tolv år", "tolvåringarna", "twelveyo", "zwölf Jahre", "zwölfjährige", "douze ans").
    /// Fails closed: a spelled-out number is only part of a bigger one when the two really make one number in one
    /// language (`endsAdultNumber`), and a year word after an age counts unless it says how long ago and nothing
    /// says it's an age ("12 years ago", "tolv år sedan", "vor 12 Jahren", "il y a douze ans", "hace doce años").
    static func mentionsMinorAge(_ tokens: [Token]) -> Bool {
        for (index, word) in tokens.map(\.word).enumerated() {
            let rest = Array(tokens[(index + 1)...])
            let digits = word.prefix { $0.isASCII && $0.isNumber }
            if !digits.isEmpty {
                guard let age = Int(digits.prefix(3)), age < 18 else { continue }
                if followsAgeWord(index, in: tokens) { return true } // "aged 12", "im Alter von 12"
                // "12yrs", "12yo", "12y" (of "12y.o."), "12-årig": the rest of the word is the first age word.
                let suffix = String(word.dropFirst(digits.count))
                let after = suffix.isEmpty ? rest : [Token(word: suffix, afterBreak: false)] + rest
                if saysAge(after, numberAt: index, in: tokens) != nil { return true }
                if suffix.isEmpty, startsRangeOfAges(rest, in: tokens, from: index + 1) { return true }
            } else if let number = numberWords[word] {
                if spelledNumberIsMinorAge(number, at: index, in: tokens) { return true }
            } else if let joined = joinedNumber(in: word), joined.number.value < 18,
                      !endsAdultNumber(joined.number, at: index, in: tokens, plural: joined.plural) {
                return true // "tolvårig", "tolvåringarna", "zwölfjährige", "twelveyo", "douzeans"
            }
        }
        return false
    }

    /// A spelled-out number under 18 that is an age: after an age word ("aged twelve", "edad: doce"; not "aged one
    /// hundred"), or before one and not the end of an adult number.
    private static func spelledNumberIsMinorAge(_ number: NumberWord, at index: Int, in tokens: [Token]) -> Bool {
        guard number.value < 18 else { return false }
        let rest = Array(tokens[(index + 1)...])
        if beginsBiggerNumber(at: index, in: tokens) { return false } // "dix-huit", "quatre-vingts", "one hundred"
        if followsAgeWord(index, in: tokens), !endsAdultNumber(number, at: index, in: tokens, plural: false) {
            return true // "aged twelve", "aged about 30 and 12"; not "aged around twenty-one"
        }
        if let plural = saysAge(rest, numberAt: index, in: tokens) {
            return !endsAdultNumber(number, at: index, in: tokens, plural: plural)
        }
        return !endsAdultNumber(number, at: index, in: tokens, plural: false)
            && startsRangeOfAges(rest, in: tokens, from: index + 1)
    }

    /// Whether the number word right after `index` (no punctuation between) makes a real compound with it, one
    /// language for both: a hundred after a unit ("one hundred", "nine hundred", "deux cents"), "quatre-vingt(s)", or
    /// the unit that ends a bigger number ("dix-huit", "soixante-dix-sept"). Any other number after it ("twelve
    /// twenty-year-olds") leaves it a minor's age.
    private static func beginsBiggerNumber(at index: Int, in tokens: [Token]) -> Bool {
        let next = index + 1
        guard next < tokens.count, !tokens[next].afterBreak, let number = numberWords[tokens[next].word],
              let unit = numberWords[tokens[index].word] else { return false }
        let shared = unit.languages.intersection(number.languages)
        if number.value >= 100 {
            return (1...9).contains(unit.value) && !shared.isDisjoint(with: [.english, .french])
        }
        if ["vingt", "vingts"].contains(tokens[next].word) { return tokens[index].word == "quatre" }
        return number.value < 20 && endsAdultNumber(number, at: next, in: tokens, plural: false)
    }

    /// A number under 18 joined to a second number that has a year or age word: "12 and a 30 year old", "12-30 years
    /// old", "12 or 13 years", "doce y treinta años". Fails closed whatever the second number is.
    private static func startsRangeOfAges(_ rest: [Token], in tokens: [Token], from start: Int) -> Bool {
        var offset = 0
        if let first = rest.first, rangeJoiners.contains(first.word) { offset += 1 }
        if offset < rest.count, articles.contains(rest[offset].word) { offset += 1 }
        guard offset < rest.count else { return false }
        let second = rest[offset].word
        if joinedNumber(in: second) != nil { return true } // "tolv- till trettioåriga", "twelve to thirtyyo"
        guard second.first?.isNumber == true || numberWords[second] != nil else { return false }
        let digits = second.prefix { $0.isASCII && $0.isNumber }
        let suffix = String(second.dropFirst(digits.count))
        let after = Array(rest[(offset + 1)...])
        let afterSecond = digits.isEmpty || suffix.isEmpty ? after : [Token(word: suffix, afterBreak: false)] + after
        return saysAge(afterSecond, numberAt: start + offset, in: tokens) != nil
    }

    private enum AgeForm {
        /// Says an age by itself ("yo", "year-old", "åring", "jährig"); plural when it can read as a count of people.
        case age(plural: Bool)
        /// A year word: an age after a number, or a span of time.
        case year
    }

    private static func ageForm(_ word: String) -> AgeForm? {
        if word == "yo" || word == "yearold" { return .age(plural: false) }
        if word == "yearolds" { return .age(plural: true) }
        if word.hasPrefix("aring") { return .age(plural: word.hasPrefix("aringar")) }
        if word.hasPrefix("arig") || word.hasPrefix("jahrig") { return .age(plural: false) }
        if yearWords.contains(word) { return .year }
        if word.hasPrefix("jahr"), !notYearStems.contains(where: { word.hasPrefix($0) }) { return .year }
        return nil
    }

    /// Whether `after` starts with an age word (after "and a half" and the like), and if so whether it is a plural
    /// that can read as a count ("year-olds", "åringar"). A bare year word that says how long ago, with no punctuation
    /// in the phrase, is no age: "12 years ago", "för tolv år sedan", "vor 12 Jahren", "hace doce años",
    /// "il y a douze ans"; with an age word after it ("old", "alt", "gammal") it is one.
    private static func saysAge(_ after: [Token], numberAt index: Int, in tokens: [Token]) -> Bool? {
        var after = after
        if let half = halfPhrases.first(where: { after.map(\.word).starts(with: $0) }) {
            after.removeFirst(half.count) // "two and a half years", "tolv och ett halvt år", "doce y medio años"
        }
        guard let first = after.first else { return nil }
        if first.word == "y" { return after.dropFirst().first?.word == "o" ? false : nil } // "12 y/o", "12 y.o."
        switch ageForm(first.word) {
        case nil:
            return nil
        case .age(let plural):
            return plural
        case .year:
            let next = after.dropFirst().first
            if let next, ageQualifiers.contains(next.word) { return next.word == "olds" }
            return saysTimeAgo(first, next: next, numberAt: index, in: tokens) ? nil : false
        }
    }

    /// "12 years ago", "för tolv år sedan", "vor 12 Jahren", "hace doce años", "il y a douze ans", with nothing but
    /// spaces and hyphens between the words.
    private static func saysTimeAgo(_ year: Token, next: Token?, numberAt index: Int, in tokens: [Token]) -> Bool {
        guard !year.afterBreak else { return false }
        if let next, next.word == "ago", !next.afterBreak { return true }
        guard !tokens[index].afterBreak else { return false }
        let before = tokens[..<index]
        if let previous = before.last, ["vor", "hace"].contains(previous.word) { return true }
        if before.suffix(3).map(\.word) == ["il", "y", "a"], !before.suffix(2).contains(where: \.afterBreak) {
            return true
        }
        // Swedish only with "för" before and "sedan" right after: "tolv år, sedan naken" is still an age.
        guard year.word == "ar", let next, next.word == "sedan", !next.afterBreak else { return false }
        return before.last?.word == "for"
    }

    /// An age word right before the number, or with "of", "between", "from", "von", "zwischen", "de", "entre", "av",
    /// "mellan" between: "aged 12", "age: 12", "ages 12 to 14", "aged between 12 and 14", "at the age of 12",
    /// "im Alter von zwölf", "edad: doce", "à l'âge de douze", "i åldern tolv".
    /// Walks back over other numbers, joiners ("and", "to"), link words ("of", "between") and approximate words
    /// ("about", "just", "unos", "ungefär"), across commas, so lists and approximate ages count: "aged 30 and 12",
    /// "ages 18, 16 and 12", "aged about 12", "edad de unos doce".
    private static func followsAgeWord(_ index: Int, in tokens: [Token]) -> Bool {
        var position = index - 1
        var commonWordAt: Int? // the earliest common word since the last number
        while position >= 0 {
            if isAgeLead(at: position, in: tokens) { return true }
            guard index - position <= 60 else {
                // A list too long to follow: it counts only with an age word earlier in the same sentence.
                return sentenceHasAgeLead(before: position, in: tokens)
            }
            let word = tokens[position].word
            if isNumber(word) {
                // A common word after a number in the list ends it only with a comma or full stop right before it or
                // right after it ("25 or older, 3", "32, no 2"); without one the list goes on ("19, or younger 12").
                if let common = commonWordAt {
                    if tokens[common].afterPause || tokens[min(common + 1, index)].afterPause { return false }
                    commonWordAt = nil
                }
                position -= 1
                continue
            }
            if let length = comparisonPhraseLength(endingAt: position, in: tokens) {
                position -= length // "no more than 12", "up to 12"
                continue
            }
            let before = tokens[max(0, position - 2)...position].map(\.word) // hedge phrases are 3 words
            if let hedge = hedgePhrases.first(where: { before.suffix($0.count).elementsEqual($0) }) {
                position -= hedge.count // "more or less", "plus ou moins"
                continue
            }
            if commonApproximateWords.contains(word) {
                commonWordAt = position
            } else if !(rangeJoiners.contains(word) || ageLinkWords.contains(word) || approximateWords.contains(word)) {
                return false
            }
            position -= 1
        }
        return false
    }

    /// The length of a `comparisonPhrases` entry that ends at `position` with a number after it, only approximate or
    /// link words between and no comma or full stop: "under 12", "under about 12", "menos de doce".
    private static func comparisonPhraseLength(endingAt position: Int, in tokens: [Token]) -> Int? {
        let next = skippingQualifiers(from: position + 1, in: tokens, commonWords: false)
        guard next < tokens.count, isNumber(tokens[next].word), !tokens[next].afterPause else { return nil }
        let words = tokens[...position].map(\.word)
        return comparisonPhrases.filter { words.suffix($0.count).elementsEqual($0) }.map(\.count).max()
    }

    private static func sentenceHasAgeLead(before position: Int, in tokens: [Token]) -> Bool {
        var position = position
        while position >= 0 {
            if isAgeLead(at: position, in: tokens) { return true }
            // A stop between two numbers is list numbering ("18. 19. 12"), not the end of a sentence.
            if tokens[position].afterStop, !(position > 0 && isNumber(tokens[position].word)
                                              && isNumber(tokens[position - 1].word)) {
                return false
            }
            position -= 1
        }
        return false
    }

    /// An age word, or Swedish/German "åldrar(na)", "Altern" with a number after it and no comma or full stop
    /// between (a colon, link or approximate words may come between): "åldrarna 12 och 14", "åldrar: 12",
    /// "im Altern von zwölf"; not "genom åldrarna, 3 …" or "Nacktheit und Altern, 3 …".
    private static func isAgeLead(at position: Int, in tokens: [Token]) -> Bool {
        let word = tokens[position].word
        if ageLeadWords.contains(word) { return true }
        guard contextAgeLeadWords.contains(word) else { return false }
        let next = skippingQualifiers(from: position + 1, in: tokens, commonWords: true)
        return next < tokens.count && !tokens[next].afterPause && isNumber(tokens[next].word)
    }

    /// The first token from `start` on that isn't a link word, an approximate word, a hedge phrase ("more or less")
    /// or, with `commonWords`, a common word, stopping at a comma or full stop: what the forward checks skip before a
    /// number.
    private static func skippingQualifiers(from start: Int, in tokens: [Token], commonWords: Bool) -> Int {
        var next = start
        while next < tokens.count, !tokens[next].afterPause {
            let ahead = tokens[next...].prefix(3)
            if let hedge = hedgePhrases.first(where: { phrase in
                ahead.count >= phrase.count && ahead.prefix(phrase.count).map(\.word) == phrase
                    && !ahead.prefix(phrase.count).dropFirst().contains(where: \.afterPause)
            }) {
                next += hedge.count
                continue
            }
            let word = tokens[next].word
            guard ageLinkWords.contains(word) || approximateWords.contains(word)
                || (commonWords && commonApproximateWords.contains(word)) else { break }
            next += 1
        }
        return next
    }

    private static func isNumber(_ word: String) -> Bool {
        word.first?.isNumber == true || numberWords[word] != nil
    }

    /// What `ContentLimits.check` should judge while Improve streams: the text without the number and year words at
    /// its very end ("… carved 12 years" → "… carved"), which can only be judged once the next words show whether they
    /// are an age ("12 years ago" or "12 years old"). The final answer is always judged whole.
    static func withoutTrailingAgeWords(_ text: String) -> String {
        var chunks = text.split(separator: " ", omittingEmptySubsequences: false)
        while let last = chunks.last {
            // Only age words in both readings of invisible characters, like `check`.
            let chunk = String(last)
            guard [false, true].allSatisfy({ words(in: chunk, spacingInvisibles: $0).allSatisfy(isAgeTailWord) }) else {
                break
            }
            chunks.removeLast()
        }
        return chunks.joined(separator: " ")
    }

    /// The text without a last word that has no space or punctuation after it yet, as a stream may still add to it.
    static func withoutUnfinishedWord(_ text: String) -> String {
        guard let last = text.last, last.isLetter || last.isNumber else { return text }
        return String(text[..<(text.lastIndex { !($0.isLetter || $0.isNumber) }.map(text.index(after:)) ?? text.startIndex)])
    }

    private static func isAgeTailWord(_ word: String) -> Bool {
        if word.first?.isNumber == true || ageQualifiers.contains(word) || ageLeadWords.contains(word) { return true }
        if numberWords[word] != nil || compoundOnes[word] != nil || ageForm(word) != nil { return true }
        if halfPhrases.contains(where: { $0.contains(word) }) || ["y", "o"].contains(word) || ageLinkWords.contains(word) {
            return true
        }
        return joinedNumber(in: word) != nil
    }

    /// A number word joined to any age word ("tolvårig", "tolvåringarna", "zwölfjährigen", "twelveyo", "douzeans").
    private static func joinedNumber(in word: String) -> (number: NumberWord, plural: Bool)? {
        for split in word.indices.dropFirst() {
            let prefix = String(word[..<split])
            guard let number = numberWords[prefix] ?? compoundOnes[prefix] else { continue }
            switch ageForm(String(word[split...])) {
            case .age(let plural): return (number, plural)
            case .year: return (number, false)
            case nil: continue
            }
        }
        return nil
    }

    /// Whether the spelled-out number at `index` (1–17) is the end of a bigger one of 18 or more, in one language with
    /// that language's joiner: tens and a unit ("twenty-one", "trente-deux"), Spanish "treinta y dos", a hundred
    /// before it ("one hundred and twelve", "hundra och tolv", "cent douze", "ciento doce"), French "dix-huit",
    /// "dix-neuf", 60 or 80 and 10–19 ("soixante-douze", "soixante et onze", "quatre-vingt-dix-sept"). Nothing else
    /// counts, nothing across a comma or full stop, and a plural that can read as a count ("a hundred
    /// twelve-year-olds", "twenty one-year-olds") stays a minor's age.
    private static func endsAdultNumber(_ unit: NumberWord, at index: Int, in tokens: [Token], plural: Bool) -> Bool {
        guard index > 0, !tokens[index].afterBreak else { return false }
        var position = index - 1
        let joiner = numberJoiners.contains(tokens[position].word) ? tokens[position].word : nil
        if joiner != nil {
            guard position > 0, !tokens[position].afterBreak else { return false }
            position -= 1
        }
        guard let previous = numberWords[tokens[position].word] else { return false }
        let shared = previous.languages.intersection(unit.languages)
        if previous.value >= 100 { return !plural && hundredJoins(shared, with: joiner) }
        let isTensAndUnit = previous.value >= 20 && previous.value % 10 == 0 && (1...9).contains(unit.value)
        switch joiner {
        case nil:
            if isTensAndUnit, !shared.isDisjoint(with: [.english, .french]) {
                return !(plural && tokens[index].afterSpace)
            }
            return shared.contains(.french) && endsFrenchNumber(unit.value, after: position, in: tokens)
        case "y":
            return isTensAndUnit && shared.contains(.spanish) // treinta y dos
        case "et":
            return unit.value == 11 && shared.contains(.french) && frenchSixtyOrEighty(at: position, in: tokens)
        default:
            return false
        }
    }

    /// "hundred and twelve", "cent douze", "ciento doce", "one hundred twelve". Swedish and German write these as one
    /// word, and Spanish "cien" takes no unit, so those fail closed.
    private static func hundredJoins(_ shared: Set<Language>, with joiner: String?) -> Bool {
        switch joiner {
        case nil: return !shared.isDisjoint(with: [.english, .french, .spanish])
        case "and": return shared.contains(.english)
        default: return false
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
}
