import Foundation

public enum PromptError: Error, Equatable {
    case empty
    case tooLong(max: Int)
}

/// Turns the user's text into the prompt the model gets: the user's words first, then the profile's style.
public enum ProfilePreset {
    public static let maxPromptLength = 2000

    /// Remove ignores the user's text: the masked area is filled with background.
    static let removeFill = "empty background that continues the surrounding scene seamlessly, matching its light and texture"

    /// Replace works on a crop centred on the mask, so the object must be placed in the centre or the model draws it
    /// outside the mask, where it is discarded (spike "Replace recipe").
    static let replacePlacement = "in the centre of the picture, matching the surrounding scene's light and perspective"

    static func style(for profile: Profile) -> String {
        switch profile {
        case .photo: return "photograph, natural light, sharp detail"
        case .cartoon: return "cartoon illustration, bold clean outlines, flat colours"
        case .mangaAnime: return "anime style illustration, clean line art, cel shading"
        case .art: return "fine art painting, expressive brushwork"
        case .text: return "clean legible typography, correct spelling"
        }
    }

    /// The longest object name Remove sends; longer names are cut.
    public static let maxRemoveTargetLength = 100

    /// `removeTarget` (Remove only): what is being removed. When given, Remove runs as an instruction on the masked crop,
    /// "remove the <target>" (the M1 engine check: 4/4 clean); when empty, the masked area is filled with background.
    public static func styledPrompt(_ prompt: String, profile: Profile, task: ImageTask,
                                    removeTarget: String? = nil) throws -> String {
        let style = style(for: profile)
        if task == .remove {
            if let target = removeInstructionTarget(removeTarget) { return "remove the \(target)" }
            return "\(removeFill), \(style)"
        }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw PromptError.empty }
        guard text.count <= maxPromptLength else { throw PromptError.tooLong(max: maxPromptLength) }
        switch task {
        case .replace: return "\(text), \(replacePlacement), \(style)"
        case .create, .instruct, .remove: return "\(text), \(style)"
        }
    }

    /// The trimmed object name, cut to `maxRemoveTargetLength`; nil when there is none.
    public static func removeInstructionTarget(_ target: String?) -> String? {
        let text = (target ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(maxRemoveTargetLength))
    }
}
