import CoreGraphics
import Foundation

/// The user-facing text: messages for failed jobs and opens, and the notes and captions the views show.
public extension StudioState {
    private nonisolated static let gib: Double = 1_073_741_824
    private nonisolated static let gigabyte: Double = 1_000_000_000

    /// The note on the running (or last) job's size: made smaller for free memory, or at the model's largest size.
    var sizeNote: String? {
        if steppedDown { return "Made smaller to fit free memory" }
        return largestSide.map { "Made at \($0) × \($0), the largest size for this model" }
    }

    /// What an Extend without a description shows (canvas and history).
    nonisolated static func extendedCaption(_ layout: ExtendLayout) -> String {
        switch layout {
        case .wider: return "Extended to 16:9"
        case .taller: return "Extended to 9:16"
        case .square: return "Extended to a square"
        case .zoomOut: return "Zoomed out"
        }
    }

    /// What an Upscale shows (canvas and history).
    nonisolated static func upscaledCaption(_ factor: UpscaleFactor) -> String {
        "Upscaled \(factor.displayName)"
    }

    /// Why a factor button is greyed out (its help and accessibility hint).
    nonisolated static func upscaleUnavailableHelp(_ reason: UpscaleUnavailable) -> String {
        switch reason {
        case .tooLarge: return "The result would be over \(OutputLimits.maxPixels / 1_000_000) megapixels."
        }
    }

    /// Why a layout button is greyed out (its help and accessibility hint).
    nonisolated static func extendUnavailableHelp(_ layout: ExtendLayout, reason: ExtendUnavailable) -> String {
        switch (reason, layout) {
        case (.alreadyThatShape, .wider): return "This image is already 16:9 or wider."
        case (.alreadyThatShape, .taller): return "This image is already 9:16 or taller."
        case (.alreadyThatShape, .square): return "This image is already square."
        case (.alreadyThatShape, .zoomOut): return "This image can't grow this way."
        case (.imageTooThin, .wider): return "This image is too tall and thin to grow this way."
        case (.imageTooThin, .taller): return "This image is too wide and thin to grow this way."
        case (.imageTooThin, _): return "This image is too thin to grow this way."
        case (.canvasTooThin, .zoomOut): return "This image is too long and narrow to zoom out at this Mac's image size."
        case (.canvasTooThin, _): return "This image is too long and narrow for this layout at this Mac's image size."
        case (.imageTooSmall, _):
            return "This image is too small to extend: it needs at least \(Compositor.minimumSourceSide) pixels on each side."
        }
    }

    /// The edit canvas's label while Extend previews the new size.
    nonisolated static func extendGrowthLabel(_ size: CGSize) -> String {
        "The image will grow to \(Int(size.width)) × \(Int(size.height))."
    }

    /// A history thumbnail's label: its text, or for an Extend without one the layout used, or Upscale's factor.
    nonisolated static func historyLabel(_ item: HistoryItem) -> String {
        guard item.prompt.isEmpty else { return item.prompt }
        switch item.task {
        case .extend: return item.layout.map(extendedCaption) ?? "Extended"
        case .upscale: return item.upscaleFactor.map(upscaledCaption) ?? "Upscaled"
        default: return "Image"
        }
    }

    /// The user-facing text for a failed job. Never includes the raw error. (One flat, exhaustive case per error reads
    /// best here, so the case count is the complexity.)
    static func message(for error: JobError) -> String { // swiftlint:disable:this cyclomatic_complexity
        switch error {
        case let .prompt(error):
            return message(for: error)
        case .selection(.unsupportedMac):
            return "imagen needs a Mac with Apple Silicon and at least 16 GB of memory."
        case let .selection(.needsMoreMemory(tier)):
            return "This needs a Mac with at least \(tier.minimumMemoryGB ?? 16) GB of memory."
        case .selection(.featureUnavailable):
            return "This isn't available yet. It's planned for a later version."
        case .selection(.notInstalled), .modelMissing:
            return "The model for this isn't on this Mac. Download it in Settings → Models."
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
        case let .tooManyReferences(max):
            return "Use up to \(max) images. Remove one and try again."
        case let .contentRefused(reason):
            return reason.message
        case .adultTextOnly:
            return "Uncensored styles make images from text only."
        case .adultNeedsImagenImage:
            return "Uncensored styles can change only images imagen made on this Mac."
        case let .layoutUnavailable(layout, reason):
            return layout.map { extendUnavailableHelp($0, reason: reason) } ?? "Choose a layout first."
        case .upscaleTooLarge:
            return "The result would be over \(OutputLimits.maxPixels / 1_000_000) megapixels."
        case .missingUpscaleFactor:
            return "Choose how much larger first."
        case .engine, .composite:
            return "Something went wrong while making the image. Try again."
        case .save:
            return "The image couldn't be saved. Check that the output folder exists and has free space."
        case .cancelled:
            return "Cancelled."
        case .unsupportedTask:
            return "That can't be run as a job."
        }
    }

    private static func message(for error: PromptError) -> String {
        switch error {
        case .empty: return "Describe what you want to see."
        case let .tooLong(max): return "The description is too long. Use at most \(max) characters."
        }
    }

    /// The user-facing text for a download that failed (Settings → Models, or the studio's banner).
    static func message(for error: DownloadError) -> String {
        switch error {
        case let .notEnoughDisk(needed, _):
            // Disk sizes in GB as Finder counts them (decimal).
            return "Not enough disk space: the model needs \(gigabytes(needed, unit: gigabyte)) GB."
        case .needsSignIn:
            return "Hugging Face didn't accept your token, or imagen couldn't read it. Sign in again in Settings → "
                + "General."
        case .needsAccess:
            return "This model needs you to accept its terms on Hugging Face. Open the model page, accept, then try "
                + "again."
        case .badArchive:
            return "The downloaded model was damaged. Download it again."
        case .hashMismatch, .badStatus, .disallowedHost, .cancelled, .network:
            return "The download didn't finish. Check your connection and try again."
        }
    }

    /// Bytes in `unit`s with one decimal and a point ("12.4"), whatever the user's locale.
    nonisolated static func gigabytes(_ bytes: Int64, unit: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double(bytes) / unit)
    }

    /// A size on disk as Finder counts them (decimal): "7.8 GB" with one decimal, or under a gigabyte in whole
    /// megabytes, "31 MB".
    nonisolated static func diskSize(_ bytes: Int64) -> String {
        let megabytes = (Double(bytes) / 1_000_000).rounded()
        if bytes > 0, megabytes < 1000 { return "\(Int(megabytes)) MB" }
        return "\(gigabytes(bytes, unit: gigabyte)) GB"
    }

    /// This Mac's memory in whole GB as macOS counts it (binary) and its tier: "This Mac: 64 GB · Extra large".
    static func memoryLine(physicalMemory: UInt64) -> String {
        let tier = MemoryTier.tier(forPhysicalMemory: physicalMemory)
        return "This Mac: \(wholeGB(physicalMemory)) GB · \(tier == .unsupported ? "not supported" : tier.displayName)"
    }

    /// Memory in whole GB as macOS counts it (binary).
    nonisolated static func wholeGB(_ bytes: UInt64) -> Int {
        Int((Double(bytes) / gib).rounded())
    }

    /// The warning before downloading a model meant for more memory than this Mac has.
    static func moreMemoryWarning(_ variant: ModelVariant, physicalMemory: UInt64) -> String {
        let meantFor = WorkSizes.recommendedTier(for: variant)?.minimumMemoryGB.map { "\($0) GB" } ?? "more"
        return "\(variant.displayName) is meant for Macs with \(meantFor) of memory or more, and this Mac has "
            + "\(wholeGB(physicalMemory)) GB. imagen will make images smaller or stop if memory runs short."
    }

    /// Why a feature is greyed out, and how to turn it on. `forChosenTier`: a tier other than Automatic is chosen in
    /// Settings, so the model is the one recommended for that tier (as Settings → Models says).
    nonisolated static func unavailableMessage(_ feature: AppFeature, reason: FeatureUnavailableReason,
                                               downloadBytes: Int64, forChosenTier: Bool = false) -> String {
        switch reason {
        case let .noModel(recommended):
            let kind = switch feature {
            case .upscale: "an upscaling model"
            case .select: "a selection model"
            default: "an image model"
            }
            return "\(feature.displayName) needs \(kind). Download \(recommended.displayName), "
                + "\(diskSize(downloadBytes)), recommended for \(forChosenTier ? "the chosen tier" : "this Mac"), to "
                + "turn it on."
        case .unsupportedMac:
            return "\(feature.displayName) isn't available: imagen needs a Mac with Apple Silicon and at least 16 GB of "
                + "memory."
        case .notAvailableYet:
            return "\(feature.displayName) isn't available yet. It's planned for a later version."
        case let .needsMoreMemory(tier):
            return "\(feature.displayName) needs a Mac with at least \(tier.minimumMemoryGB ?? 16) GB of memory."
        }
    }

    /// The banner's message when the model's files are on this Mac but a check was cancelled (Check models).
    nonisolated static func uncheckedMessage(_ feature: AppFeature, model: ModelVariant) -> String {
        "\(model.displayName) is on this Mac but hasn't been checked yet. Check it to turn \(feature.displayName) on."
    }

    /// The banner's message when the recommended model is marked "Needs account" and no one is signed in.
    nonisolated static func signInMessage(_ feature: AppFeature, model: ModelVariant) -> String {
        "\(feature.displayName) needs \(model.displayName), which needs a Hugging Face account. Sign in to Hugging Face "
            + "in Settings → General, then download it."
    }

    /// The banner's message when some other model's files are on this Mac but unchecked (a cancelled check).
    nonisolated static func otherUncheckedMessage(_ feature: AppFeature) -> String {
        "Model files on this Mac haven't been checked yet. Check them first: \(feature.displayName) may turn on without "
            + "a download."
    }

    /// The tooltip of a greyed-out feature's control.
    nonisolated static func unavailableHelp(_ feature: AppFeature) -> String {
        if feature == .select, let model = ModelCatalog.bundled.variants.first(where: { $0.tasks.contains(.select) }) {
            return "Needs a download: \(model.displayName)"
        }
        return "\(feature.displayName) needs a model. Download one in Settings → Models."
    }

    // MARK: Click-to-select

    nonisolated static let selectLowConfidence = "Not sure about that one. Try Next outline, or Shift-click to add more."
    nonisolated static let selectNothingFound = "Nothing found there. Try another spot, or use the brush."
    nonisolated static let selectFailed = "Couldn't select there. Try another spot, or use the brush."
    nonisolated static let selectNothingToSubtract = "Nothing to take away yet."
    nonisolated static let selectPreparing = "Getting click-to-select ready…"

    /// What VoiceOver says after a click: the region's share of the image, rounded ("less than 1 %" under ½ %).
    nonisolated static func selectAnnouncement(coverage: Double) -> String {
        let percent = coverage * 100
        guard percent >= 0.5 else { return "Selected less than 1 % of the image." }
        return "Selected about \(Int(percent.rounded())) % of the image."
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

    /// The question before a model is removed.
    /// `alsoRemoves`: installed models on exactly the same files (`ModelStore.twins`), which go with it.
    static func removeQuestion(_ modelName: String, freedBytes: Int64, alsoRemoves: [String] = []) -> String {
        let twins = alsoRemoves.isEmpty ? ""
            : " and also removes \(alsoRemoves.joined(separator: " and ")), which "
                + (alsoRemoves.count == 1 ? "uses" : "use") + " the same files"
        return "Remove \(modelName)? This frees \(diskSize(freedBytes))\(twins). Features that need it are turned off "
            + "until you download it again."
    }

    /// The user-facing text for a setting that couldn't change.
    static func message(for error: SettingsError) -> String {
        switch error {
        case .notWritable: return "Choose a folder imagen can write to. The setting wasn't changed."
        case .jobRunning: return "Wait until the image is finished, or cancel it, and try again."
        case .busyBriefly: return "Try again in a moment."
        case .setByEnvironment: return "The models folder is set by IMAGEN_MODELS_ROOT and can't be changed here."
        case .deleteFailed: return "The model couldn't be removed. Check the models folder's permissions."
        case .downloading: return "Wait until the download finishes, or cancel it, and try again."
        case .needsAccount: return "Sign in to Hugging Face in Settings → General to download this model."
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

    /// A Tier setting choice as Settings lists it: "Automatic (Extra large)" for nil, else the tier's name and the Macs
    /// it is for: "Medium (24–47 GB)".
    static func tierChoiceName(_ choice: MemoryTier?, physical: MemoryTier) -> String {
        guard let choice else { return "Automatic (\(physical == .unsupported ? "not supported" : physical.displayName))" }
        guard let range = choice.memoryRangeText else { return choice.displayName }
        return "\(choice.displayName) (\(range))"
    }

    /// The note under the Tier setting when the chosen tier is above this Mac's own; nil otherwise, and nil when the
    /// Mac isn't supported at all (the tier does nothing there).
    static func tierWarning(chosen: MemoryTier?, physical: MemoryTier) -> String? {
        guard let chosen, physical != .unsupported, chosen > physical else { return nil }
        return "This Mac may not have enough memory for this tier. imagen will make images smaller or stop if memory "
            + "runs short."
    }

    /// Move to Trash took the item out of the history but couldn't move its image (or it isn't a plain image file).
    public static func trashFailedMessage(_ file: URL) -> String {
        "Removed from the history, but “\(file.lastPathComponent)” couldn't be moved to the Trash. Remove it in Finder "
            + "if you want it gone."
    }

    /// The history file couldn't be changed (read-only this session, or the disk refused).
    public static let historyRemoveFailedMessage = "The history couldn't be changed, so the image is still listed."

    /// The note under Replace's field: the style's family decides whether the new object is a photograph, drawn like the
    /// picture (`ProfilePreset.replaceLook`), and changes to a person need Edit by
    /// instruction (Replace paints only the brushed area, so "he is holding …" draws a new person there).
    public static func replaceNote(style: Style) -> String {
        if style.isAdult { return "Remade from the brushed part of this image, which imagen made; the rest stays as it is." }
        let look: String
        switch style.family {
        case .photo: look = "Made as a photograph. For a drawing or cartoon, choose a style outside Photo."
        case .art: look = "Drawn to match the picture. For a photo, choose a Photo style."
        case .text:
            look = "Drawn to match the picture. For a photo, choose a Photo style; for lettering, Generate Image or Edit "
                + "by instruction works best."
        }
        return look + " To change what someone holds or does, use Edit by instruction."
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
    /// The memory of the Macs in this tier: "24–47 GB", "64 GB or more"; nil for `.unsupported`.
    var memoryRangeText: String? {
        guard let minimum = minimumMemoryGB else { return nil }
        let next = MemoryTier.allCases.first { $0 > self }?.minimumMemoryGB
        return next.map { "\(minimum)–\($0 - 1) GB" } ?? "\(minimum) GB or more"
    }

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
