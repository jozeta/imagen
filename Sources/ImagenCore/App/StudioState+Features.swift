import Foundation

/// What the window is set to, and whether the installed models allow it.
public extension StudioState {
    /// The feature the window is set to: Generate Image, or the chosen edit.
    var currentFeature: AppFeature {
        if mode == .create { return style.isAdult ? .adult : .generate }
        if style.isAdult, editAllowsUncensored { return .adult }
        return AppFeature(task: editTask == .create ? .replace : editTask)
    }

    /// Generate is enabled; it waits while files are still opening as references, and for a click to finish.
    var canGenerate: Bool {
        mode == .create && !isRunning && !isImproving && !isSelecting && !isAddingReferences && isAvailable(currentFeature)
            && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The edit button is enabled: the edit's model is installed, an image is open and, except for Remove, Extend and
    /// Upscale, there is text; Extend needs a layout and Upscale a factor the image allows. A missing mask is reported
    /// by `edit()` instead, so the user learns what to do.
    var canEdit: Bool {
        // Replace and Instruct take no Adult style but Replace on a stamped image (`adultBlockReason`); the other edits
        // ignore it (`editStyle`).
        guard mode == .edit, !(editTakesStyle && adultBlockReason != nil), !isRunning, !isImproving, !isOpening,
              !isSelecting, source != nil, isAvailable(currentFeature) else {
            return false
        }
        switch editTask {
        case .extend: return extendLayout != nil
        case .upscale: return upscaleFactor != nil
        case .remove: return true
        default: return !editPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// The chosen edit uses the style (Replace and Instruct); Remove, Extend and Upscale take their look from the photo.
    var editTakesStyle: Bool { [.create, .replace, .instruct].contains(editTask) }

    /// The style an edit job gets: an Adult style only for Replace on a stamped image, else the default style.
    var editStyle: Style { style.isAdult && !editAllowsUncensored ? .defaultStyle : style }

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

extension StudioState {
    /// Another edit was chosen: its text field starts empty (a description for one edit means something else in the
    /// next), and Select warms up when it applies.
    func editTaskChanged() {
        editPrompt = ""
        warmUpSelection()
    }
}
