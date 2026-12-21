import Foundation
import Observation

public enum SettingsError: Error, Equatable, Sendable {
    /// The chosen folder isn't a folder the app can write to.
    case notWritable
    /// Models can't change while a job runs.
    case jobRunning
    /// `IMAGEN_MODELS_ROOT` names the models folder.
    case setByEnvironment
    case deleteFailed
}

/// One of each service for the whole app, kept in line with the settings: the models folder (its store and downloader),
/// the job runner (output folder, chosen tier) and the studio state. The engine and history stay the same for the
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
    /// Debug builds only: the tier `IMAGEN_FORCED_TIER` names, which wins over the setting and is never saved.
    private let debugTier: MemoryTier?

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
        #if DEBUG
        debugTier = environment[AppSettings.debugTierVariable].flatMap(MemoryTier.init(rawValue:))
            .flatMap { $0 == .unsupported ? nil : $0 }
        #else
        debugTier = nil
        #endif
        let store = ModelStore(root: AppSettings.modelRoot(environment: environment, settings: settings))
        self.store = store
        downloader = ModelDownloader(store: store)
        let slot = RunnerSlot()
        self.slot = slot
        studio = StudioState(run: { request, events, confirm in
            // Counted from the task's creation (`onJobStart`) to this return: a cancelled job's task can still be
            // downloading or loading.
            guard let runner = await slot.runner else {
                await slot.end()
                throw JobError.engine("No runner")
            }
            do {
                let result = try await runner.run(request, confirmDownload: confirm, events: events)
                await slot.end()
                return result
            } catch {
                await slot.end()
                throw error
            }
        }, loadHistory: { await history.all() })
        studio.restoreChoices(profile: settings.profile,
                              styles: Dictionary(uniqueKeysWithValues: Profile.allCases.map { ($0, settings.style(for: $0)) }))
        studio.onJobStart = { slot.begin() }
        studio.onChoiceChange = { [weak self] style in
            self?.settings.profile = style.profile
            self?.settings.setStyle(style)
        }
        rebuildRunner()
        refreshInstalled()
        checkModels()
    }

    public var physicalTier: MemoryTier { .tier(forPhysicalMemory: physicalMemory) }

    /// The tier the app works at: the chosen one (or the debug one), else this Mac's own; an unsupported Mac stays
    /// unsupported.
    public var tier: MemoryTier { .effective(physical: physicalTier, chosen: workingTierChoice) }

    /// The tier choice jobs use: the debug variable's, else the setting's (nil is Automatic).
    private var workingTierChoice: MemoryTier? { debugTier ?? settings.chosenTier }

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
        checkModels()
    }

    public func setAppearance(_ appearance: Appearance) {
        settings.appearance = appearance
    }

    /// Chooses the tier for the next job, lower or higher than this Mac's own; nil is Automatic.
    public func setChosenTier(_ tier: MemoryTier?) {
        settings.chosenTier = tier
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

    /// Hashes the models folder's files that have no matching verified stamp (a folder adopted in Settings or at
    /// launch, an earlier version's markers, a file changed since its check), through the studio so the window shows
    /// "Checking models…" with Cancel. Nothing starts when every file is stamped. A cancelled check is finished by the
    /// next job that needs those files.
    private func checkModels() {
        let store = store
        let unchecked = store.uncheckedComponents(in: catalog)
        guard !unchecked.isEmpty else { return }
        let slot = slot
        studio.check { [weak self] progress in
            // Counted like a job (`onJobStart` to here), so the folder can't change under a check still hashing.
            var failure: Error?
            do {
                _ = try await ModelCheck.run(unchecked, in: store, progress: progress)
            } catch {
                failure = error
            }
            await self?.refreshInstalled() // a cancelled check may have stamped some models already
            await slot.end()
            if let failure { throw failure }
        }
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
        slot.runner = JobRunner(catalog: catalog, memory: memory, chosenTier: workingTierChoice, downloader: downloader,
                                store: store, engine: engine, outputFolder: settings.outputFolder, history: history)
    }
}

/// The runner the next job uses (jobs already running keep theirs), and how many jobs' tasks haven't returned.
@MainActor @Observable private final class RunnerSlot {
    @ObservationIgnored var runner: JobRunner?
    private(set) var activeJobs = 0

    /// Counts a job from the moment its task is created, so a cancel right after can't leave a gap.
    func begin() {
        activeJobs += 1
    }

    func end() {
        activeJobs -= 1
    }
}
