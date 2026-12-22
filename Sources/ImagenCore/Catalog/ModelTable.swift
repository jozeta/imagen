import Foundation

/// One row of Settings → Models: a catalog model, what it does in the app, its size, the memory it is meant for, its
/// badges and what can be done with it.
public struct ModelRow: Identifiable, Equatable, Sendable {
    public enum Badge: Equatable, Sendable {
        /// The model this Mac's tier (or the chosen tier) uses.
        case recommended
        /// It is meant for more memory than this Mac has; it can still be downloaded, after a warning.
        case needsMoreMemory
        /// Hugging Face gives its files only to a signed-in account that accepted its terms ("Needs account").
        case needsAccount
    }

    public enum Action: Equatable, Sendable {
        /// Not installed: the bytes still to download (parts shared with an installed model and stopped downloads
        /// count only what is missing).
        case download(bytes: Int64)
        /// Downloading: the fraction done.
        case downloading(Double)
        /// Installed: the bytes removing it frees (parts another installed model uses stay).
        case remove(freedBytes: Int64)
        /// Installed, but these installed models (display names) use all its files: removing it would free nothing.
        case usedBy([String])
        /// Its files are all in place but not all checked (a cancelled check): checking turns it on, no download.
        case check
        /// Its files need a Hugging Face account and no one is signed in (Settings → General).
        case needsAccount
    }

    public let variant: ModelVariant
    /// The features it supports, in the app's order.
    public let features: [AppFeature]
    /// The full size of the model, every part counted once.
    public let totalBytes: Int64
    /// The smallest tier that uses it; nil when no tier does.
    public let recommendedTier: MemoryTier?
    public let badges: [Badge]
    public let action: Action
    /// The display name of an installed model used instead of this installed one (`ModelTable.betterInstalled`).
    public let betterInstalled: String?

    /// The note in place of Remove for `.usedBy`.
    public static func usedByText(_ names: [String]) -> String {
        "Used by \(names.joined(separator: " and ")): remove \(names.count == 1 ? "that" : "those") first."
    }

    public var id: String { variant.id }

    public init(variant: ModelVariant, features: [AppFeature], totalBytes: Int64, recommendedTier: MemoryTier?,
                badges: [Badge], action: Action, betterInstalled: String? = nil) {
        self.variant = variant
        self.features = features
        self.totalBytes = totalBytes
        self.recommendedTier = recommendedTier
        self.badges = badges
        self.action = action
        self.betterInstalled = betterInstalled
    }

    /// "Making and editing images".
    public var usedFor: String { ModelTable.usedFor(features) }

    /// "Generate Image, Replace, Remove, Edit by instruction".
    /// "Good", "Better" or "Best" next to the models that do the same job.
    public var qualityText: String? { variant.quality?.displayName }

    public var featuresText: String { features.map(\.displayName).joined(separator: ", ") }

    /// "8.3 GB" (decimal, as Finder counts).
    public var sizeText: String { StudioState.diskSize(totalBytes) }

    /// What a download or a removal would really move, when that differs from the full size.
    public var sizeDetail: String? {
        switch action {
        case let .download(bytes) where bytes != totalBytes:
            return "\(StudioState.diskSize(bytes)) to download"
        case let .remove(freed) where freed != totalBytes:
            return "Removing frees \(StudioState.diskSize(freed))"
        default:
            return nil
        }
    }

    /// "24 GB", the memory of the smallest Mac its tier covers; "—" when no tier uses it.
    public var recommendedMemoryText: String {
        recommendedTier?.minimumMemoryGB.map { "\($0) GB" } ?? "—"
    }

    /// "Memory use estimated" while the model's peaks are provisional (not yet measured on a Mac); nil otherwise.
    public var memoryNote: String? {
        variant.hasProvisionalPeaks ? "Memory use estimated" : nil
    }
}

/// Builds Settings → Models from the catalog, the models folder and this Mac.
public enum ModelTable {
    /// One row per catalog model, in catalog order. `tier` is the tier the app works at (it decides "Recommended");
    /// `physicalMemory` is this Mac's (it decides "Needs more memory"); `downloads` holds the fraction done of each
    /// model being downloaded, by ID; `signedIn`: a Hugging Face token is stored, so models marked "Needs account" can
    /// be downloaded.
    public static func rows(catalog: ModelCatalog, store: ModelStore, physicalMemory: UInt64, tier: MemoryTier,
                            downloads: [String: Double], signedIn: Bool = false,
                            adultContent: Bool = false) -> [ModelRow] {
        let physical = MemoryTier.tier(forPhysicalMemory: physicalMemory)
        let preferred = WorkSizes.preferredVariantID(tier: tier)
        let installed = Set(catalog.variants.filter { store.isInstalled($0, in: catalog) }.map(\.id))
        // Z-Image (Adult styles) is listed only while Adult content is on.
        return catalog.variants.filter { adultContent || !$0.isAdult }.map { variant in
            // A model of another engine (the upscaler) is the one every supported tier uses for its feature.
            let isFlux = variant.engine == .flux2
            let recommendedTier = isFlux || variant.isAdult ? WorkSizes.recommendedTier(for: variant) : .small
            var badges: [ModelRow.Badge] = []
            // Another engine's model: the one the app would pick for its job here (the best that fits).
            let recommended = isFlux ? variant.id == preferred
                : !variant.isAdult && variant.tasks.allSatisfy { task in
                    (try? ModelSelector.select(style: .standard, task: task, tier: tier, catalog: catalog))?.preferred.id
                        == variant.id
                }
            if recommended { badges.append(.recommended) }
            if let recommendedTier, recommendedTier > physical { badges.append(.needsMoreMemory) }
            if variant.needsAccount == true { badges.append(.needsAccount) }
            let features = variant.isAdult ? [AppFeature.adult]
                : AppFeature.allCases.filter { $0 != .adult && variant.tasks.contains($0.task) }
            let action = action(for: variant, catalog: catalog, store: store, downloads: downloads, signedIn: signedIn)
            // Only where removing it frees something; twins are never noted (`betterInstalled`).
            let better: String?
            if case .remove = action {
                better = betterInstalled(than: variant, installed: installed, tier: tier, catalog: catalog)?.displayName
            } else {
                better = nil
            }
            return ModelRow(variant: variant, features: features,
                            totalBytes: catalog.downloadSize(of: variant), recommendedTier: recommendedTier,
                            badges: badges, action: action, betterInstalled: better)
        }
    }

    private static func action(for variant: ModelVariant, catalog: ModelCatalog, store: ModelStore,
                               downloads: [String: Double], signedIn: Bool) -> ModelRow.Action {
        if let fraction = downloads[variant.id] { return .downloading(fraction) }
        if store.isInstalled(variant, in: catalog) {
            let keepers = store.keepers(of: variant, in: catalog)
            if !keepers.isEmpty { return .usedBy(keepers.map(\.displayName)) }
            return .remove(freedBytes: store.freedSize(variant, in: catalog))
        }
        if store.isPresent(variant, in: catalog) { return .check }
        if variant.needsAccount == true, !signedIn { return .needsAccount }
        return .download(bytes: store.bytesToDownload(variant, in: catalog))
    }

    /// One section of Settings → Models: the models with the same "Used for".
    public struct Group: Equatable, Sendable {
        public let title: String
        public let rows: [ModelRow]
    }

    /// The sections' order; any other "Used for" comes after them.
    static let groupOrder = ["Making and editing images", "Making images", "Editing images"]

    /// The rows in groups by what they are used for, each sorted by recommended memory (smallest first; none last),
    /// then by download size, then by name.
    public static func groups(_ rows: [ModelRow]) -> [Group] {
        let titles = groupOrder.filter { title in rows.contains { $0.usedFor == title } }
            + Set(rows.map(\.usedFor)).subtracting(groupOrder).sorted()
        return titles.map { title in
            Group(title: title, rows: rows.filter { $0.usedFor == title }.sorted { left, right in
                let tiers = (left.recommendedTier ?? .xlarge, right.recommendedTier ?? .xlarge)
                if tiers.0 != tiers.1 { return tiers.0 < tiers.1 }
                if left.totalBytes != right.totalBytes { return left.totalBytes < right.totalBytes }
                return left.variant.displayName < right.variant.displayName
            })
        }
    }

    /// What a model is for, from its features.
    public static func usedFor(_ features: [AppFeature]) -> String {
        let makes = features.contains { $0.makesImages }
        let edits = features.contains { $0.editsImages }
        switch (makes, edits) {
        case (true, true): return "Making and editing images"
        case (true, false): return "Making images"
        case (false, true): return "Editing images"
        case (false, false): return "—"
        }
    }
}
