import Foundation

/// The prompt split into words for the age check (`ContentLimits+Age.swift`), each with the marks before it.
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
}
