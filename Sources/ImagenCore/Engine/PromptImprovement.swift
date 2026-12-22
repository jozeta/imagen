import Foundation

/// ✨ Improve prompt: what the installed Qwen3 text encoder is told, and how its answer is cleaned for the prompt field.
/// The engine runs it (`ImageEngine.improve`); `JobRunner.improve` picks the model, checks memory and the content limits.
public enum PromptImprovement {
    /// The longest answer, in tokens. Klein encodes at most 512 tokens, and 40–80 words need about 100 (post-M1 spike).
    public static let maxTokens = 200

    /// Improve makes no image, so its catalog peak is recorded at side 0 (`WorkKind.improve`).
    public static let side = 0

    /// The system prompt for a style: one set of rules, with a style line and a hint per family (photo, art, text).
    /// Art styles also give their look's words (`Style.look`): with the name alone the model described a photo.
    /// The post-M1 spike's prompt, plus its findings: English output always, only visible details, unclear input
    /// returned unchanged, no preamble. Names no artist, studio, brand or font, like the style presets.
    /// The name an Uncensored style goes by in Improve's instructions.
    static func adultName(_ style: Style) -> String {
        switch style {
        case .adultPainting: return "Adult painting"
        case .adultIllustration: return "Adult illustration"
        default: return "Adult photo"
        }
    }

    public static func systemPrompt(for style: Style) -> String {
        let name = style.displayName
        let look: String
        let hint: String
        switch style.family {
        case _ where style.isAdult:
            // A fixed name, not the on-screen "Uncensored …": the model is told the people are adults.
            look = "\(adultName(style)), \(style.look)"
            hint = "Every person in it is a fictional adult: describe them as adults over 25, with their build, face, "
                + "hair, pose and clothing, then the setting, lighting and composition."
        case .photo:
            look = "a realistic photograph, \(name) style"
            hint = "Describe it as a real photograph: setting, camera angle, lighting, composition, materials, mood."
        case .art:
            look = "an illustration or artwork in the \(name) style (\(style.look))"
            hint = "Describe it as the style would draw it: line, shading, colour, the subject's pose and expression, "
                + "setting, lighting and composition."
        case .text:
            look = "a design whose main element is lettering, in the \(name) style"
            hint = "Describe the lettering's look, material and colour, the background, lighting and composition."
        }
        return """
            You rewrite short image ideas into one detailed prompt for an image generator. The chosen style is: \(look). \
            Rules: Write in English, whatever language the user wrote in. Describe only what can be seen: no sounds, \
            smells or feelings of touch. Keep the user's subject, count, colours and intent exactly; never replace or \
            drop what they asked for. \(hint) Do not add any written text, letters, signs, logos or captions unless the \
            user asked for text. If they did, keep their exact words in quotation marks and spell them exactly. Do not \
            name real people, artists, brands, studios or fictional characters. If the input is unclear or is not a \
            description of an image, return it unchanged. Write 40 to 80 words, one paragraph. Output only the \
            rewritten prompt, nothing else: no title, no preamble, no notes.
            """
    }

    /// The model's answer as the prompt field shows it: without Qwen3's (empty) thinking block, on one line, trimmed.
    /// Works on a partial answer while it streams: an unfinished thinking block, or its tag still arriving, shows nothing.
    public static func cleaned(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: .regularExpression)
        if let open = text.range(of: "<think>") { text = String(text[..<open.lowerBound]) }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if !line.isEmpty, "<think>".hasPrefix(line) { return "" }
        return line
    }
}
