import Foundation

/// What the window is set to, and whether the installed models allow it.
public extension StudioState {
    /// The feature the window is set to: Generate Image, or the chosen edit.
    var currentFeature: AppFeature {
        mode == .create ? .generate : AppFeature(task: editTask == .create ? .replace : editTask)
    }

    /// Model files are being hashed ("Checking models…").
    var isCheckingModels: Bool {
        if case .checking = phase { return true }
        return false
    }

    /// Whether the installed models allow the feature (a feature not listed counts as available).
    func isAvailable(_ feature: AppFeature) -> Bool {
        availability[feature]?.isAvailable ?? true
    }
}
