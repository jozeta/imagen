#if DEBUG
import Foundation

/// Debug builds only: a state the window opens in for the README screenshots, so they can be taken without using the
/// window by hand. Set with `IMAGEN_SCREENSHOT_STATE` (`edit-mask`, `edit-empty`, `no-models`, `done`, `styles`,
/// `create-references`, `improve` or `extend`); `IMAGEN_SCREENSHOT_IMAGE` names the image, `IMAGEN_SCREENSHOT_PROMPT` the
/// description, `IMAGEN_SCREENSHOT_STYLE` (a `Style` raw value) the style, `IMAGEN_SCREENSHOT_REFERENCES` the reference
/// images (paths separated by `:`), `IMAGEN_SCREENSHOT_ORIGINAL` the text before Improve and `IMAGEN_SCREENSHOT_LAYOUT`
/// (an `ExtendLayout` raw value, default `wider`) Extend's layout. No scene starts a job or
/// a download. Release builds don't contain this.
public enum ScreenshotScene: Equatable, Sendable {
    /// Edit, Replace: the image open, brushed over its lower middle (the bench in the README's photo), and what goes
    /// there typed in.
    case editMask(image: URL, prompt: String)
    /// Edit with no image open: the "Open an image" state.
    case editEmpty
    /// Generate Image with a description, greyed out as on a Mac with no model yet (whatever the models folder holds):
    /// the banner offers this Mac's model.
    case noModels(prompt: String)
    /// Create showing a finished image and its description.
    case done(image: URL, prompt: String)
    /// Generate Image with `style` chosen (default 90s dark antihero), showing the image when one is named.
    case styles(image: URL?, prompt: String, style: Style)
    /// Generate Image with numbered reference images over the prompt.
    case references(images: [URL], prompt: String, style: Style)
    /// Generate Image with an improved description and the way back to `original`.
    case improve(prompt: String, original: String, style: Style)
    /// Edit, Extend: the image open with `layout` chosen (if the image allows it) and its new size outlined.
    case extend(image: URL, prompt: String, layout: ExtendLayout)

    public static let stateVariable = "IMAGEN_SCREENSHOT_STATE"
    public static let imageVariable = "IMAGEN_SCREENSHOT_IMAGE"
    public static let promptVariable = "IMAGEN_SCREENSHOT_PROMPT"
    public static let styleVariable = "IMAGEN_SCREENSHOT_STYLE"
    public static let referencesVariable = "IMAGEN_SCREENSHOT_REFERENCES"
    public static let originalVariable = "IMAGEN_SCREENSHOT_ORIGINAL"
    public static let layoutVariable = "IMAGEN_SCREENSHOT_LAYOUT"
    /// `general` or `models`: also opens Settings on that tab.
    public static let settingsVariable = "IMAGEN_SCREENSHOT_SETTINGS"

    /// The scene the environment asks for; nil when none is asked for, or it needs an image and none is named.
    public static func from(environment: [String: String]) -> ScreenshotScene? {
        let image = environment[imageVariable].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        let prompt = environment[promptVariable].flatMap { $0.isEmpty ? nil : $0 }
        let style = environment[styleVariable].flatMap(Style.init(rawValue:))
        switch environment[stateVariable] {
        case "edit-mask":
            return image.map { .editMask(image: $0, prompt: prompt ?? "a small wooden boat") }
        case "edit-empty":
            return .editEmpty
        case "no-models":
            return .noModels(prompt: prompt ?? "a lighthouse at dusk")
        case "done":
            return image.map { .done(image: $0, prompt: prompt ?? "a lighthouse at dusk") }
        case "styles":
            return .styles(image: image, prompt: prompt ?? "a black dog sitting on a city street at night",
                           style: style ?? .darkAntihero)
        case "create-references":
            let references = (environment[referencesVariable] ?? "").split(separator: ":").map {
                URL(fileURLWithPath: String($0))
            }
            guard !references.isEmpty else { return nil }
            return .references(images: references,
                               prompt: prompt ?? "the man from image 1 sitting in the armchair from image 2",
                               style: style ?? .standard)
        case "improve":
            return .improve(prompt: prompt ?? "A black dog sitting on a quiet city street at night, wet asphalt "
                                + "reflecting warm streetlights.",
                            original: environment[originalVariable].flatMap { $0.isEmpty ? nil : $0 } ?? "a black dog",
                            style: style ?? .standard)
        case "extend":
            return image.map { .extend(image: $0, prompt: prompt ?? "",
                                       layout: environment[layoutVariable].flatMap(ExtendLayout.init(rawValue:)) ?? .wider) }
        default:
            return nil
        }
    }
}

public extension AppServices {
    /// Puts the studio in `scene`; `noModels` makes every feature need a model until the app quits.
    func stageScreenshot(_ scene: ScreenshotScene) async throws {
        if case .noModels = scene { hidesInstalledModels = true }
        try await studio.stage(scene)
    }
}
#endif
