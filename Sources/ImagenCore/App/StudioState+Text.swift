import Foundation

/// The user-facing text: messages for failed jobs and opens, and the notes and captions the views show.
public extension StudioState {
    private static let gib: Double = 1_073_741_824
    private static let gigabyte: Double = 1_000_000_000

    /// The user-facing text for a failed job. Never includes the raw error. (One flat, exhaustive case per error reads
    /// best here, so the case count is the complexity.)
    static func message(for error: JobError) -> String { // swiftlint:disable:this cyclomatic_complexity
        switch error {
        case let .prompt(error):
            return message(for: error)
        case .selection(.unsupportedMac):
            return "imagen needs a Mac with Apple Silicon and at least 16 GB of memory."
        case .selection(.featureUnavailable):
            return "This isn't available yet. It's planned for a later version."
        case let .memory(needed, available):
            // Memory in GB as macOS counts it (binary), like "16 GB of memory".
            return "Not enough free memory: this needs about \(gigabytes(needed, unit: gib)) GB, "
                + "\(gigabytes(available, unit: gib)) GB is free. Quit other apps and try again."
        case .sizeUnavailable:
            return "This size isn't available on this Mac yet."
        case .imageTooSmall:
            return "This image is too small to edit (at least 64 × 64 pixels)."
        case .areaTooThin:
            return "This area is too long and thin to edit here. Brush a slightly larger area and try again."
        case .mask(.empty):
            return "Brush over the part you want to change first."
        case .missingSource:
            return "Open an image first."
        case .downloadDeclined:
            return "The model wasn't downloaded."
        case let .download(error):
            return message(for: error)
        case .engine, .composite:
            return "Something went wrong while making the image. Try again."
        case .save:
            return "The image couldn't be saved. Check that the output folder exists and has free space."
        case .cancelled:
            return "Cancelled."
        }
    }

    private static func message(for error: PromptError) -> String {
        switch error {
        case .empty: return "Describe what you want to see."
        case let .tooLong(max): return "The description is too long. Use at most \(max) characters."
        }
    }

    private static func message(for error: DownloadError) -> String {
        switch error {
        case let .notEnoughDisk(needed, _):
            // Disk sizes in GB as Finder counts them (decimal).
            return "Not enough disk space: the model needs \(gigabytes(needed, unit: gigabyte)) GB."
        case .hashMismatch, .badStatus, .disallowedHost, .cancelled, .network:
            return "The download didn't finish. Check your connection and try again."
        }
    }

    /// Bytes in `unit`s with one decimal and a point ("12.4"), whatever the user's locale.
    static func gigabytes(_ bytes: Int64, unit: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double(bytes) / unit)
    }

    /// A size on disk in GB as Finder counts them (decimal), with one decimal: "7.8 GB".
    static func diskSize(_ bytes: Int64) -> String {
        "\(gigabytes(bytes, unit: gigabyte)) GB"
    }

    /// This Mac's memory in whole GB as macOS counts it (binary) and its tier: "Mac memory: 64 GB (Extra large tier)".
    static func memoryLine(physicalMemory: UInt64) -> String {
        let wholeGB = Int((Double(physicalMemory) / gib).rounded())
        let tier = MemoryTier.tier(forPhysicalMemory: physicalMemory)
        return "Mac memory: \(wholeGB) GB (\(tier == .unsupported ? "not supported" : "\(tier.displayName) tier"))"
    }

    /// A model's size in Settings, and what deleting it frees when part of it is shared with another model.
    static func modelSizeText(total: Int64, freed: Int64) -> String {
        freed == total ? diskSize(total) : "\(diskSize(total)) · deleting frees \(diskSize(freed)) (the rest is shared)"
    }

    /// The note under a finished image that isn't in the history: where it was saved, and for a read-only history
    /// which file can't be updated.
    static func historyNote(_ problem: HistoryProblem, savedIn file: URL) -> String {
        let saved = "Saved to \(file.deletingLastPathComponent().path), but it couldn't be added to history."
        switch problem {
        case .notAdded:
            return saved
        case let .readOnly(history):
            return "\(saved) History can't be updated: \(history.path) can't be read or replaced."
        }
    }

    /// When a setting couldn't change for a reason imagen didn't expect.
    static let settingFailedMessage = "The setting couldn't be changed. Try again."

    /// The question before a model is deleted.
    static func deleteQuestion(_ modelName: String) -> String {
        "Delete \(modelName)? It will download again the next time it's needed."
    }

    /// The user-facing text for a setting that couldn't change.
    static func message(for error: SettingsError) -> String {
        switch error {
        case .notWritable: return "Choose a folder imagen can write to. The setting wasn't changed."
        case .jobRunning: return "Wait until the image is finished, or cancel it, and try again."
        case .setByEnvironment: return "The models folder is set by IMAGEN_MODELS_ROOT and can't be changed here."
        case .deleteFailed: return "The model couldn't be deleted. Check the models folder's permissions."
        }
    }

    /// The accessibility value of a progress bar: "40 percent".
    static func percentText(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded())) percent"
    }

    /// The user-facing text for an image that couldn't be opened.
    static func message(for error: ImageLoadError) -> String {
        switch error {
        case .notAnImage:
            return "This file isn't an image imagen can open."
        case .tooLarge, .fileTooBig:
            return "This image is too large. imagen opens images up to 100 megapixels and 300 MB."
        case .unreadable:
            return "This image couldn't be read. It may be damaged or no longer there."
        }
    }

    /// The note under the instruction: how large an image Edit by instruction works at, for a work-size side
    /// ("about 1 megapixel", "about 2.4 megapixels").
    static func instructNote(side: Int) -> String {
        let megapixels = Double(side * side) / 1_000_000
        let text = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), megapixels)
        let number = text.hasSuffix(".0") ? String(text.dropLast(2)) : text
        return "Edits by instruction work at about \(number) \(number == "1" ? "megapixel" : "megapixels")."
    }

    /// A Tier setting choice as Settings lists it: "Automatic (Extra large)" for nil, else the tier's name.
    static func tierChoiceName(_ choice: MemoryTier?, physical: MemoryTier) -> String {
        guard let choice else { return "Automatic (\(physical == .unsupported ? "not supported" : physical.displayName))" }
        return choice.displayName
    }

    /// The note under the Tier setting when the chosen tier is above this Mac's own; nil otherwise, and nil when the
    /// Mac isn't supported at all (the tier does nothing there).
    static func tierWarning(chosen: MemoryTier?, physical: MemoryTier) -> String? {
        guard let chosen, physical != .unsupported, chosen > physical else { return nil }
        return "This Mac may not have enough memory for this tier. imagen will make images smaller or stop if memory "
            + "runs short."
    }

    /// The instruct note for this style on this Mac; nil when the Mac can't edit at all.
    static func instructNote(style: Style, tier: MemoryTier, catalog: ModelCatalog) -> String? {
        guard let selection = try? ModelSelector.select(style: style, task: .instruct, tier: tier, catalog: catalog) else {
            return nil
        }
        return instructNote(side: selection.maxSide)
    }

    /// The caption under the size buttons: the shape and the pixel size Create makes on this Mac ("Square · 2048 × 2048"),
    /// or only the shape when the Mac can't create.
    static func sizeCaption(_ aspect: AspectRatio, style: Style, tier: MemoryTier) -> String {
        guard let side = WorkSizes.maxSide(tier: tier, kind: .create, style: style) else { return aspect.displayName }
        let size = aspect.size(side: side)
        return "\(aspect.displayName) · \(size.width) × \(size.height)"
    }
}

public extension AspectRatio {
    var displayName: String {
        switch self {
        case .square: return "Square"
        case .landscape: return "Landscape"
        case .portrait: return "Portrait"
        }
    }
}

public extension MemoryTier {
    /// The tier's name as the sidebar and Settings show it.
    var displayName: String {
        switch self {
        case .unsupported: return "Not supported"
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        case .xlarge: return "Extra large"
        }
    }
}
