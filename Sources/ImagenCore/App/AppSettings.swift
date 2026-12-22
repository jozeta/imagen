import Foundation

public enum Appearance: String, CaseIterable, Sendable {
    case dark, light
}

/// The user's settings, kept in `UserDefaults` (injected, so tests use their own suite). Values that can't be read
/// fall back to the defaults. `AppServices` checks and applies changes; this type only stores them.
public struct AppSettings {
    private enum Key {
        static let outputFolder = "outputFolder"
        static let modelFolder = "modelFolder"
        static let appearance = "appearance"
        static let chosenTier = "tier"
        /// The hidden test setting this one grew from; read once by `init`, then removed.
        static let earlierTier = "forcedTier"
        static let style = "style"
        static let maskTool = "maskTool"
        static let adultContent = "adultContent"
        static let blurAdultThumbnails = "blurAdultThumbnails"
        static let characters = "characters"
        /// Written by the three-profile version: the last profile, and each profile's own last style.
        static let legacyProfile = "profile"
        static func legacyStyle(_ profile: String) -> String { "style.\(profile)" }
    }

    /// The app's own defaults domain: the bundle identifier, or the executable's name when unbundled (`swift run`).
    public static var appDomain: String { Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName }

    /// Names another models folder (for tests and development); wins over the setting.
    public static let modelsRootVariable = "IMAGEN_MODELS_ROOT"

    private let defaults: UserDefaults

    /// `savedDomain` is the domain `defaults` saves to (the app's own; a test's suite name): the earlier tier is read
    /// only from there.
    public init(defaults: UserDefaults = .standard, savedDomain: String = AppSettings.appDomain) {
        self.defaults = defaults
        // One-time move of an earlier saved choice to the new key. Only the saved value counts: `defaults` also sees
        // launch arguments, and a `-forcedTier` argument must never become a saved tier.
        if let old = defaults.persistentDomain(forName: savedDomain)?[Key.earlierTier] as? String {
            if defaults.object(forKey: Key.chosenTier) == nil, MemoryTier(rawValue: old).map({ $0 != .unsupported }) == true {
                defaults.set(old, forKey: Key.chosenTier)
            }
            defaults.removeObject(forKey: Key.earlierTier)
        }
    }

    /// `~/Pictures/imagen`, made on the first save.
    public static var defaultOutputFolder: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true)
        return pictures.appendingPathComponent("imagen", isDirectory: true)
    }

    /// Where finished images are saved. Default `~/Pictures/imagen`.
    public var outputFolder: URL {
        get { folder(Key.outputFolder) ?? Self.defaultOutputFolder }
        set { defaults.set(newValue.path, forKey: Key.outputFolder) }
    }

    /// Where models are kept. Default `ModelStore.defaultRoot`; `IMAGEN_MODELS_ROOT` overrides it (`modelRoot`).
    public var modelFolder: URL {
        get { folder(Key.modelFolder) ?? ModelStore.defaultRoot }
        set { defaults.set(newValue.path, forKey: Key.modelFolder) }
    }

    public var appearance: Appearance {
        get { defaults.string(forKey: Key.appearance).flatMap(Appearance.init(rawValue:)) ?? .dark }
        set { defaults.set(newValue.rawValue, forKey: Key.appearance) }
    }

    /// The tier chosen in Settings, lower or higher than this Mac's own; nil is Automatic (this Mac's own). A stored
    /// value that can't be read, or `unsupported`, is Automatic.
    public var chosenTier: MemoryTier? {
        get { defaults.string(forKey: Key.chosenTier).flatMap(MemoryTier.init(rawValue:)).flatMap { $0 == .unsupported ? nil : $0 } }
        set {
            if let newValue { defaults.set(newValue.rawValue, forKey: Key.chosenTier) } else {
                defaults.removeObject(forKey: Key.chosenTier)
            }
        }
    }

    /// The last chosen style. Default Photo Standard; a value that can't be read is ignored. Until a style is chosen,
    /// the three-profile version's last profile and its style are read (that profile's default when it had none).
    public var style: Style {
        get {
            if let stored = defaults.string(forKey: Key.style) { return Style(rawValue: stored) ?? .defaultStyle }
            return legacyStyle ?? .defaultStyle
        }
        set { defaults.set(newValue.rawValue, forKey: Key.style) }
    }

    /// Settings → General → Adult content: shows the Adult styles (Z-Image). Default off; turning it on is confirmed in
    /// Settings first.
    public var adultContent: Bool {
        get { defaults.bool(forKey: Key.adultContent) }
        set { defaults.set(newValue, forKey: Key.adultContent) }
    }

    /// Settings → General → Adult content: Adult thumbnails in the history stay blurred until shown. Default on.
    public var blurAdultThumbnails: Bool {
        get { defaults.object(forKey: Key.blurAdultThumbnails) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.blurAdultThumbnails) }
    }

    /// The saved characters (`SavedCharacter`), at most `SavedCharacter.maxCount`; unreadable or refused ones are left out.
    public var characters: [SavedCharacter] {
        get { SavedCharacterList.decode(defaults.data(forKey: Key.characters)) }
        set { defaults.set(SavedCharacterList.encode(newValue), forKey: Key.characters) }
    }

    /// How Replace and Remove mark the mask. Default the brush; a value that can't be read is the brush.
    public var maskTool: MaskTool {
        get { defaults.string(forKey: Key.maskTool).flatMap(MaskTool.init(rawValue:)) ?? .brush }
        set { defaults.set(newValue.rawValue, forKey: Key.maskTool) }
    }

    private var legacyStyle: Style? {
        let defaultStyles: [String: Style] = ["photo": .standard, "artCartoon": .cartoon, "text": .text]
        guard let profile = defaults.string(forKey: Key.legacyProfile), let fallback = defaultStyles[profile] else {
            return nil
        }
        let stored = defaults.string(forKey: Key.legacyStyle(profile)).flatMap(Style.init(rawValue:))
        return stored ?? fallback
    }

    private func folder(_ key: String) -> URL? {
        guard let path = defaults.string(forKey: key), path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    // MARK: - Rules

    /// The models folder in use: `IMAGEN_MODELS_ROOT` (when set and not empty), else the setting.
    public static func modelRoot(environment: [String: String], settings: AppSettings) -> URL {
        if let path = environment[modelsRootVariable], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return settings.modelFolder
    }

    /// The Tier setting's choices: Automatic (nil), then every tier a Mac can work at.
    public static let tierChoices: [MemoryTier?] = [nil] + MemoryTier.allCases.filter { $0 != .unsupported }

    /// Debug builds only: names a tier that wins over the setting for this launch and is never saved (screenshots).
    public static let debugTierVariable = "IMAGEN_FORCED_TIER"

    /// A chosen folder must exist, be a folder (symbolic links resolved) and be writable.
    public static func isWritableFolder(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
            && FileManager.default.isWritableFile(atPath: path)
    }
}
