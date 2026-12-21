import Foundation
import Observation

public enum SettingsError: Error, Equatable, Sendable {
    /// The chosen folder isn't a folder the app can write to.
    case notWritable
    /// Models can't change while a job runs.
    case jobRunning
    /// `IMAGEN_MODELS_ROOT` names the models folder.
    case setByEnvironment
    /// A forced tier can only be lower than this Mac's own.
    case tierNotLower
    case deleteFailed
}

/// One of each service for the whole app, kept in line with the settings: the models folder (its store and downloader),
/// the job runner (output folder, forced tier) and the studio state. The engine and history stay the same for the
/// app's life. Each job uses the runner current when it starts, so a change applies to the next job; the models
/// folder and deletes wait until no job's task is left, cancelled ones included (`isBusy`).
@MainActor @Observable public final class AppServices {
    public let catalog: ModelCatalog
    public let studio: StudioState
    public let physicalMemory: UInt64
    public private(set) var settings: AppSettings
    public private(set) var store: ModelStore
    /// Counts the store/downloader sets made (tests check that choosing the current folder makes none).
    private(set) var storeGeneration = 0
    /// The installed models, in catalog order.
    public private(set) var installed: [ModelVariant] = []
    /// `IMAGEN_MODELS_ROOT` names the models folder, so the setting doesn't apply.
    public let modelFolderFromEnvironment: Bool

    @ObservationIgnored private let slot: RunnerSlot
    @ObservationIgnored private let memory: MemoryProbe
    @ObservationIgnored private let engine: ImageEngine
    @ObservationIgnored private let history: HistoryStore
    @ObservationIgnored private var downloader: ModelDownloader

    public init(catalog: ModelCatalog, settings: AppSettings, environment: [String: String], memory: MemoryProbe,
                engine: ImageEngine, history: HistoryStore) {
        self.catalog = catalog
        self.settings = settings
        self.memory = memory
        self.engine = engine
        self.history = history
        physicalMemory = memory.physicalMemory
        modelFolderFromEnvironment = !(environment[AppSettings.modelsRootVariable] ?? "").isEmpty
        let store = ModelStore(root: AppSettings.modelRoot(environment: environment, settings: settings))
        self.store = store
        downloader = ModelDownloader(store: store)
        let slot = RunnerSlot()
        self.slot = slot
        studio = StudioState(run: { request, events, confirm in
            // Counted from entry to return: a cancelled job's task can still be downloading or loading.
            guard let runner = await slot.begin() else { throw JobError.engine("No runner") }
            do {
                let url = try await runner.run(request, confirmDownload: confirm, events: events)
                await slot.end()
                return url
            } catch {
                await slot.end()
                throw error
            }
        }, loadHistory: { await history.all() })
        // A stored tier that isn't below this Mac's own (stale, or edited by hand) is dropped.
        if let forced = settings.forcedTier, !AppSettings.forcedTierChoices(below: physicalTier).contains(forced) {
            self.settings.forcedTier = nil
        }
        studio.restoreChoices(profile: settings.profile,
                              styles: Dictionary(uniqueKeysWithValues: Profile.allCases.map { ($0, settings.style(for: $0)) }))
        studio.onChoiceChange = { [weak self] style in
            self?.settings.profile = style.profile
            self?.settings.setStyle(style)
        }
        rebuildRunner()
        refreshInstalled()
    }

    public var physicalTier: MemoryTier { .tier(forPhysicalMemory: physicalMemory) }

    /// The tier the app works at: this Mac's own, or the lower forced one.
    public var tier: MemoryTier { .effective(physical: physicalTier, forced: settings.forcedTier) }

    /// A job is running, or a cancelled job's task hasn't returned yet, so models can't be moved or deleted.
    public var isBusy: Bool { studio.isRunning || slot.activeJobs > 0 }

    public func setOutputFolder(_ url: URL) throws {
        guard AppSettings.isWritableFolder(url) else { throw SettingsError.notWritable }
        settings.outputFolder = url.standardizedFileURL
        rebuildRunner()
    }

    /// Switches to another models folder (with its own store and downloader); the models already in it count as
    /// installed. Nothing is moved or copied.
    public func setModelFolder(_ url: URL) throws {
        guard !modelFolderFromEnvironment else { throw SettingsError.setByEnvironment }
        guard !isBusy else { throw SettingsError.jobRunning }
        guard AppSettings.isWritableFolder(url) else { throw SettingsError.notWritable }
        settings.modelFolder = url.standardizedFileURL
        // The same folder keeps its store and downloader (one downloader per folder).
        guard settings.modelFolder.standardizedFileURL.path != store.root.standardizedFileURL.path else { return }
        storeGeneration += 1
        store = ModelStore(root: settings.modelFolder)
        downloader = ModelDownloader(store: store)
        rebuildRunner()
        refreshInstalled()
    }

    public func setAppearance(_ appearance: Appearance) {
        settings.appearance = appearance
    }

    /// nil goes back to this Mac's own tier.
    public func setForcedTier(_ tier: MemoryTier?) throws {
        if let tier, !AppSettings.forcedTierChoices(below: physicalTier).contains(tier) {
            throw SettingsError.tierNotLower
        }
        settings.forcedTier = tier
        rebuildRunner()
    }

    /// Deletes the model's files, keeping those another installed model shares.
    public func delete(_ variant: ModelVariant) throws {
        guard !isBusy else { throw SettingsError.jobRunning }
        defer { refreshInstalled() }
        do {
            try store.delete(variant, in: catalog)
        } catch {
            throw SettingsError.deleteFailed
        }
    }

    /// Reads which models are installed (after a download, or when Settings or About opens).
    public func refreshInstalled() {
        let current = store.installedVariants(in: catalog)
        if current != installed { installed = current }
    }

    /// Bytes on disk of an installed model, shared parts included.
    public func size(of variant: ModelVariant) -> Int64 {
        store.installedSize(variant, in: catalog)
    }

    /// Bytes deleting the model would free (parts another installed model uses stay).
    public func freedSize(of variant: ModelVariant) -> Int64 {
        store.freedSize(variant, in: catalog)
    }

    private func rebuildRunner() {
        slot.runner = JobRunner(catalog: catalog, memory: memory, forcedTier: settings.forcedTier, downloader: downloader,
                                store: store, engine: engine, outputFolder: settings.outputFolder, history: history)
    }
}

/// The runner the next job uses (jobs already running keep theirs), and how many jobs' tasks haven't returned.
@MainActor @Observable private final class RunnerSlot {
    @ObservationIgnored var runner: JobRunner?
    private(set) var activeJobs = 0

    func begin() -> JobRunner? {
        guard let runner else { return nil }
        activeJobs += 1
        return runner
    }

    func end() {
        activeJobs -= 1
    }
}
