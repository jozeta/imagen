/// A feature of the app that needs a model. Each runs one `ImageTask`; a model supports the features whose task its
/// catalog entry lists. New features (reference images, Improve prompt, Upscale…) are added here with their task.
public enum AppFeature: String, CaseIterable, Sendable {
    case generate, replace, remove, instruct

    public init(task: ImageTask) {
        switch task {
        case .create: self = .generate
        case .replace: self = .replace
        case .remove: self = .remove
        case .instruct: self = .instruct
        }
    }

    public var task: ImageTask {
        switch self {
        case .generate: return .create
        case .replace: return .replace
        case .remove: return .remove
        case .instruct: return .instruct
        }
    }

    /// The feature's name as the window and Settings show it.
    public var displayName: String {
        switch self {
        case .generate: return "Generate Image"
        case .replace: return "Replace"
        case .remove: return "Remove"
        case .instruct: return "Edit by instruction"
        }
    }

    /// Whether the feature makes a new image (rather than editing one).
    var makesImages: Bool { self == .generate }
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
