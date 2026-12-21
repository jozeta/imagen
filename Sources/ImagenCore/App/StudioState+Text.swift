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

    /// The instruct note for this profile on this Mac; nil when the Mac can't edit at all.
    static func instructNote(profile: Profile, tier: MemoryTier, catalog: ModelCatalog) -> String? {
        guard let selection = try? ModelSelector.select(profile: profile, task: .instruct, tier: tier, catalog: catalog) else {
            return nil
        }
        return instructNote(side: selection.maxSide)
    }

    /// The caption under the size buttons: the shape and the pixel size Create makes on this Mac ("Square · 2048 × 2048"),
    /// or only the shape when the Mac can't create.
    static func sizeCaption(_ aspect: AspectRatio, profile: Profile, tier: MemoryTier) -> String {
        guard let side = WorkSizes.maxSide(tier: tier, kind: .create, profile: profile) else { return aspect.displayName }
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
