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
        static let forcedTier = "forcedTier"
        static let profile = "profile"
        static func style(_ profile: Profile) -> String { "style.\(profile.rawValue)" }
    }

    /// Names another models folder (for tests and development); wins over the setting.
    public static let modelsRootVariable = "IMAGEN_MODELS_ROOT"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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

    /// A lower tier to test with (the hidden setting), or nil for this Mac's own.
    public var forcedTier: MemoryTier? {
        get { defaults.string(forKey: Key.forcedTier).flatMap(MemoryTier.init(rawValue:)).flatMap { $0 == .unsupported ? nil : $0 } }
        set {
            if let newValue { defaults.set(newValue.rawValue, forKey: Key.forcedTier) } else {
                defaults.removeObject(forKey: Key.forcedTier)
            }
        }
    }

    /// The last chosen profile. Default Photo; an earlier version's profile value (photo, cartoon, mangaAnime, art,
    /// text) reads as the profile it is now part of, and anything else as Photo.
    public var profile: Profile {
        get {
            let stored = defaults.string(forKey: Key.profile)
            return stored.flatMap(Profile.init(rawValue:)) ?? Style(legacyProfile: stored)?.profile ?? .photo
        }
        set { defaults.set(newValue.rawValue, forKey: Key.profile) }
    }

    /// The profile's last chosen style. Default the profile's own (Standard, Cartoon, Text); when none is stored, an
    /// earlier version's profile value counts (art → Art); a stored value that isn't one of the profile's styles is
    /// ignored.
    public func style(for profile: Profile) -> Style {
        let stored = defaults.string(forKey: Key.style(profile)).flatMap(Style.init(rawValue:))
        let legacy = Style(legacyProfile: defaults.string(forKey: Key.profile))
        return [stored, legacy].compactMap { $0 }.first { $0.profile == profile } ?? profile.defaultStyle
    }

    /// Stores `style` as its profile's last chosen style.
    public mutating func setStyle(_ style: Style) {
        defaults.set(style.rawValue, forKey: Key.style(style.profile))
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

    /// The tiers the hidden setting offers: only those below this Mac's own (a forced tier never raises it).
    public static func forcedTierChoices(below physical: MemoryTier) -> [MemoryTier] {
        MemoryTier.allCases.filter { $0 != .unsupported && $0 < physical }
    }

    /// A chosen folder must exist, be a folder (symbolic links resolved) and be writable.
    public static func isWritableFolder(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
            && FileManager.default.isWritableFile(atPath: path)
    }
}
