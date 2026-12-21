import Foundation

/// What the content limits judge while Improve streams its answer: the text without words that the next ones may
/// still change.
extension ContentLimits {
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
}
