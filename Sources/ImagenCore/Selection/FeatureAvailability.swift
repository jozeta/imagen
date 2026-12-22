/// A feature of the app that needs a model. Each runs one `ImageTask`; a model supports the features whose task its
/// catalog entry lists. New features (Upscale…) are added here with their task. ✨ Improve prompt runs the text encoder
/// of the model Generate Image would use, so it counts as a `.create` feature (`init(task:)` never gives it). Click to
/// select (`select`) is a tool in Replace and Remove with its own model, not a job.
public enum AppFeature: String, CaseIterable, Sendable {
    case generate, replace, remove, instruct, extend, improve, upscale, select

    public init(task: ImageTask) {
        switch task {
        case .create: self = .generate
        case .replace: self = .replace
        case .remove: self = .remove
        case .instruct: self = .instruct
        case .extend: self = .extend
        case .upscale: self = .upscale
        case .select: self = .select
        }
    }

    public var task: ImageTask {
        switch self {
        case .generate, .improve: return .create
        case .replace: return .replace
        case .remove: return .remove
        case .instruct: return .instruct
        case .extend: return .extend
        case .upscale: return .upscale
        case .select: return .select
        }
    }

    /// The feature's name as the window and Settings show it.
    public var displayName: String {
        switch self {
        case .generate: return "Generate Image"
        case .replace: return "Replace"
        case .remove: return "Remove"
        case .instruct: return "Edit by instruction"
        case .extend: return "Extend"
        case .improve: return "Improve prompt"
        case .upscale: return "Upscale"
        case .select: return "Click to select"
        }
    }

    /// Whether the feature makes a new image.
    var makesImages: Bool { self == .generate }

    /// Whether the feature changes an opened image.
    var editsImages: Bool { [.replace, .remove, .instruct, .extend, .upscale, .select].contains(self) }
}

/// Why a feature can't be used on this Mac right now.
public enum FeatureUnavailableReason: Equatable, Sendable {
    /// No installed model does it; `recommended` is the one this Mac's tier would use.
    case noModel(recommended: ModelVariant)
    /// The Mac has too little memory for any model.
    case unsupportedMac
    /// No model in the catalog does it yet.
    case notAvailableYet
}

/// Whether a feature can be used with the models installed, and if so with which one.
public enum FeatureAvailability: Equatable, Sendable {
    /// The model a job would start from (the memory guard may still pick a smaller one or a smaller size).
    case available(ModelVariant)
    case unavailable(FeatureUnavailableReason)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    /// The rule the studio greys features out by: what `ModelSelector` would pick among the installed models.
    public static func of(_ feature: AppFeature, tier: MemoryTier, installed: Set<String>,
                          catalog: ModelCatalog) -> FeatureAvailability {
        do {
            let selection = try ModelSelector.select(style: .defaultStyle, task: feature.task, tier: tier,
                                                     catalog: catalog, installed: installed)
            return .available(selection.preferred)
        } catch SelectionError.unsupportedMac {
            return .unavailable(.unsupportedMac)
        } catch SelectionError.notInstalled {
            guard let recommended = try? ModelSelector.select(style: .defaultStyle, task: feature.task, tier: tier,
                                                              catalog: catalog).preferred else {
                return .unavailable(.notAvailableYet)
            }
            return .unavailable(.noModel(recommended: recommended))
        } catch {
            return .unavailable(.notAvailableYet)
        }
    }
}
