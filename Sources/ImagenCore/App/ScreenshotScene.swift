#if DEBUG
import Foundation

/// Debug builds only: a state the window opens in for the README screenshots, so they can be taken without using the
/// window by hand. Set with `IMAGEN_SCREENSHOT_STATE` (`edit-mask`, `edit-empty`, `no-models`, `done` or `styles`);
/// `IMAGEN_SCREENSHOT_IMAGE` names the image, `IMAGEN_SCREENSHOT_PROMPT` the description and `IMAGEN_SCREENSHOT_STYLE`
/// (a `Style` raw value) the style of `styles`. No scene starts a job or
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

    public static let stateVariable = "IMAGEN_SCREENSHOT_STATE"
    public static let imageVariable = "IMAGEN_SCREENSHOT_IMAGE"
    public static let promptVariable = "IMAGEN_SCREENSHOT_PROMPT"
    public static let styleVariable = "IMAGEN_SCREENSHOT_STYLE"
    /// `general` or `models`: also opens Settings on that tab.
    public static let settingsVariable = "IMAGEN_SCREENSHOT_SETTINGS"

    /// The scene the environment asks for; nil when none is asked for, or it needs an image and none is named.
    public static func from(environment: [String: String]) -> ScreenshotScene? {
        let image = environment[imageVariable].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        let prompt = environment[promptVariable].flatMap { $0.isEmpty ? nil : $0 }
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
            let style = environment[styleVariable].flatMap(Style.init(rawValue:)) ?? .darkAntihero
            return .styles(image: image, prompt: prompt ?? "a black dog sitting on a city street at night", style: style)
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
