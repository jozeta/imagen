import Foundation
import Observation

public enum SettingsError: Error, Equatable, Sendable {
    /// The chosen folder isn't a folder the app can write to.
    case notWritable
    /// Models can't change while a job runs.
    case jobRunning
    /// A click-to-select or a cancelled job's task is finishing: a moment's wait.
    case busyBriefly
    /// Models can't be removed, and the models folder can't change, while a model downloads.
    case downloading
    /// `IMAGEN_MODELS_ROOT` names the models folder.
    case setByEnvironment
    case deleteFailed
    /// The model's files need a Hugging Face account and no one is signed in (Settings → General).
    case needsAccount
}

/// One of each service for the whole app, kept in line with the settings: the models folder (its store and downloader),
/// the job runner (output folder, chosen tier) and the studio state. The engine and history stay the same for the
/// app's life. Each job uses the runner current when it starts, so a change applies to the next job; the models
/// folder and removals wait until no job's task is left, cancelled ones included, and no download runs (`isBusy`).
///
/// Models download only when the user asks (Settings → Models, or the studio's banner for a feature without a
/// model), through the one downloader of the models folder. Which features the installed models allow is kept in
/// the studio (`StudioState.availability`).
@MainActor @Observable public final class AppServices {
    public let catalog: ModelCatalog
    public let studio: StudioState
    public let physicalMemory: UInt64
    /// The optional Hugging Face account, for models marked "Needs account".
    public let account: HuggingFaceAccount
    /// This Mac's provenance key (the Keychain in the app); nil stamps nothing.
    let provenanceKeys: ProvenanceKeyStore?
    public internal(set) var settings: AppSettings
    public private(set) var store: ModelStore
    /// Counts the store/downloader sets made (tests check that choosing the current folder makes none).
    private(set) var storeGeneration = 0
    /// The installed models, in catalog order.
    public private(set) var installed: [ModelVariant] = []
    /// `IMAGEN_MODELS_ROOT` names the models folder, so the setting doesn't apply.
    public let modelFolderFromEnvironment: Bool
    /// The models downloading now, by ID, with the fraction done.
    public private(set) var downloads: [String: Double] = [:]
    /// Why a model's last download failed, by model ID (cleared when that model's download starts again).
    public internal(set) var downloadFailures: [String: String] = [:]
    /// The Hugging Face page of a model whose download was refused for its terms, by model ID (cleared with its
    /// failure).
    public internal(set) var modelPages: [String: URL] = [:]
    /// Models whose last download was refused for the token, by ID (cleared with their failure).
    public internal(set) var signInAgain: Set<String> = []
    /// Bumped on the main actor whenever a Save or Remove changes the token.
    @ObservationIgnored private var tokenChanges = 0
    /// Debug builds only: the tier `IMAGEN_FORCED_TIER` names, which wins over the setting and is never saved.
    private let debugTier: MemoryTier?

    @ObservationIgnored private let slot: RunnerSlot
    @ObservationIgnored private let memory: MemoryProbe
    @ObservationIgnored private let engine: ImageEngine
    @ObservationIgnored private let upscaler: UpscaleEngine
    @ObservationIgnored private let segmenter: SegmentEngine
    @ObservationIgnored private let inpainter: InpaintEngine
    @ObservationIgnored private let history: HistoryStore
    @ObservationIgnored private var downloader: ModelDownloader
    @ObservationIgnored private let makeDownloader: (ModelStore, @escaping @Sendable () -> String?) -> ModelDownloader
    /// The running downloads, by model ID, with a token so a finished download's late progress is ignored.
    @ObservationIgnored private var downloadTasks: [String: (token: UUID, task: Task<Void, Never>)] = [:]
    #if DEBUG
    /// The `noModels` screenshot: every feature needs a model, whatever is installed.
    @ObservationIgnored var hidesInstalledModels = false {
        didSet { updateAvailability() }
    }
    #endif

    /// `makeDownloader` makes the downloader of a models folder with the account's token provider (tests give one
    /// without network). `account` is the Hugging Face account (tests give one with an in-memory store).
    public init(catalog: ModelCatalog, settings: AppSettings, environment: [String: String], memory: MemoryProbe,
                engine: ImageEngine, upscaler: UpscaleEngine, segmenter: SegmentEngine,
                inpainter: InpaintEngine = NoInpaintEngine(), history: HistoryStore, account: HuggingFaceAccount,
                provenanceKeys: ProvenanceKeyStore? = nil,
                makeDownloader: @escaping (ModelStore, @escaping @Sendable () -> String?) -> ModelDownloader
                    = { ModelDownloader(store: $0, token: $1) }) {
        self.catalog = catalog
        self.account = account
        self.provenanceKeys = provenanceKeys
        self.makeDownloader = makeDownloader
        self.settings = settings
        self.memory = memory
        self.engine = engine
        self.upscaler = upscaler
        self.segmenter = segmenter
        self.inpainter = inpainter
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
        downloader = makeDownloader(store, account.tokenProvider)
        let slot = RunnerSlot()
        self.slot = slot
        studio = StudioState(run: Self.run(through: slot), loadHistory: { await history.all() },
                             removeHistory: { try await history.remove(id: $0) },
                             improve: Self.improve(through: slot), referenceURL: { history.referenceURL($0) },
                             select: Self.select(through: slot))
        studio.setAdultContent(settings.adultContent)
        studio.blurAdultThumbnails = settings.blurAdultThumbnails
        studio.characters = settings.characters
        studio.restoreStyle(settings.style)
        studio.restoreMaskTool(settings.maskTool)
        studio.onJobStart = { slot.begin() }
        account.onRemoved = { [weak self] in
            self?.tokenChanges += 1
            self?.cancelGatedDownloads()
            self?.clearSignInPrompts()
        }
        account.onSaved = { [weak self] in
            self?.tokenChanges += 1
            self?.clearSignInPrompts()
        }
        studio.onChoiceChange = { [weak self] style in self?.settings.style = style }
        studio.onMaskToolChange = { [weak self] tool in self?.settings.maskTool = tool }
        studio.onSelectModelMissing = { [weak self] in self?.refreshInstalled() }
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

    /// A job (or a models check, or ✨ Improve) is running, or a cancelled one's task hasn't returned yet: models
    /// can't be downloaded, removed or moved.
    public var isJobRunning: Bool { studio.isRunning || studio.isImproving || slot.activeJobs > 0 }

    /// A job runs or a model downloads, so models can't be removed and the models folder can't change.
    public var isBusy: Bool { isJobRunning || !downloads.isEmpty }

    public func setOutputFolder(_ url: URL) throws {
        guard AppSettings.isWritableFolder(url) else { throw SettingsError.notWritable }
        settings.outputFolder = url.standardizedFileURL
        rebuildRunner()
    }

    /// Switches to another models folder (with its own store and downloader); the models already in it count as
    /// installed. Nothing is moved or copied.
    public func setModelFolder(_ url: URL) throws {
        guard !modelFolderFromEnvironment else { throw SettingsError.setByEnvironment }
        try requireIdle()
        guard AppSettings.isWritableFolder(url) else { throw SettingsError.notWritable }
        settings.modelFolder = url.standardizedFileURL
        // The same folder keeps its store and downloader (one downloader per folder).
        guard settings.modelFolder.standardizedFileURL.path != store.root.standardizedFileURL.path else { return }
        storeGeneration += 1
        store = ModelStore(root: settings.modelFolder)
        downloader = makeDownloader(store, account.tokenProvider)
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
        updateAvailability()
    }

    /// Deletes the model's files, keeping those another installed model shares.
    public func delete(_ variant: ModelVariant) throws {
        try requireIdle()
        defer { refreshInstalled() }
        do {
            try store.delete(variant, in: catalog)
        } catch {
            throw SettingsError.deleteFailed
        }
    }

    /// Reads which models are installed (after a download, or when Settings or About opens), and so which features
    /// the studio allows.
    public func refreshInstalled() {
        let current = store.installedVariants(in: catalog)
        if current != installed { installed = current }
        // An installed model needs no sign-in prompt.
        let installedIDs = Set(current.map(\.id))
        if !signInAgain.isDisjoint(with: installedIDs) { clearSignInPrompts { !installedIDs.contains($0) } }
        updateAvailability()
    }

    /// Whether the installed models allow the feature, at the tier the app works at.
    public func availability(of feature: AppFeature) -> FeatureAvailability {
        var installedIDs = Set(installed.map(\.id))
        #if DEBUG
        if hidesInstalledModels { installedIDs = [] }
        #endif
        return .of(feature, tier: tier, installed: installedIDs, catalog: catalog)
    }

    /// Settings → Models: every catalog model with its size, memory, badges and action.
    public var modelRows: [ModelRow] {
        ModelTable.rows(catalog: catalog, store: store, physicalMemory: physicalMemory, tier: tier, downloads: downloads,
                        signedIn: account.isSignedIn, adultContent: settings.adultContent)
    }

    /// Bytes still to download for the model (what is shared with an installed model, or already fetched, is not).
    public func bytesToDownload(_ variant: ModelVariant) -> Int64 {
        store.bytesToDownload(variant, in: catalog)
    }

    // MARK: - Downloads

    /// Starts downloading the model (Settings → Models, or the studio's banner); progress shows in `downloads`.
    /// Nothing happens if it is installed or downloading already. Refused while a job runs, and for a model marked
    /// "Needs account" while no one is signed in to Hugging Face. Before the Keychain has been read (`.unknown`), such
    /// a download reads it first (off the main actor) and ends with the sign-in message when there is no token.
    public func download(_ variant: ModelVariant) throws {
        guard !isJobRunning else {
            throw studio.isRunning || studio.isImproving ? SettingsError.jobRunning : SettingsError.busyBriefly
        }
        let gated = variant.needsAccount == true
        guard !gated || !account.isSignedOut else { throw SettingsError.needsAccount }
        // Z-Image only while Adult content is on (its row is hidden otherwise).
        guard !variant.isAdult || settings.adultContent else { return }
        guard downloads[variant.id] == nil, !store.isInstalled(variant, in: catalog) else { return }
        let token = UUID()
        downloads[variant.id] = 0
        downloadFailures[variant.id] = nil
        modelPages[variant.id] = nil
        signInAgain.remove(variant.id)
        let (downloader, catalog, account) = (downloader, catalog, account)
        let task = Task { [weak self] in
            if gated, !account.isSignedIn {
                await account.refresh()
                guard account.isSignedIn else {
                    self?.downloadEnded(variant, token: token, refusedStored: true, failure: SettingsError.needsAccount)
                    return
                }
            }
            let (stream, progress) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
            let consumer = Task { @MainActor [weak self] in
                for await fraction in stream { self?.progressed(variant.id, token: token, fraction: fraction) }
            }
            // Token changes so far, taken just before the token is read (after any refresh that waited for a Save).
            // A sign-in refusal after a later Save or Remove may be about the replaced token, so it asks nothing.
            // Cost: a genuine refusal of a token saved during the download shows the generic message; pressing
            // Download again asks correctly. No Keychain read is needed to judge it.
            let changesAtStart = self?.tokenChanges
            // The token this download sends, read off the main actor (only for a model marked "Needs account").
            let sent: String? = gated ? await Task.detached { account.tokenProvider() }.value : nil
            var failure: Error?
            do {
                try await downloader.download(variant, catalog: catalog, sentToken: gated ? .some(sent) : .none) {
                    progress.yield($0)
                }
            } catch {
                failure = error
            }
            progress.finish()
            await consumer.value
            let refusedStored = self?.tokenChanges == changesAtStart
            self?.downloadEnded(variant, token: token, refusedStored: refusedStored, failure: failure)
        }
        downloadTasks[variant.id] = (token, task)
    }

    /// Stops the downloads of models marked "Needs account" (the token they send was just removed); public models'
    /// downloads go on.
    private func cancelGatedDownloads() {
        for (id, running) in downloadTasks where catalog.variant(id: id)?.needsAccount == true {
            running.task.cancel()
        }
    }

    /// Stops the model's download; what it fetched stays, so the next download resumes.
    public func cancelDownload(_ variant: ModelVariant) {
        downloadTasks[variant.id]?.task.cancel()
    }

    private func progressed(_ id: String, token: UUID, fraction: Double) {
        guard downloadTasks[id]?.token == token else { return }
        downloads[id] = fraction
    }

    /// `refusedStored`: no Save or Remove changed the token since the download started.
    private func downloadEnded(_ variant: ModelVariant, token: UUID, refusedStored: Bool, failure: Error?) {
        guard downloadTasks[variant.id]?.token == token else { return }
        downloadTasks[variant.id] = nil
        downloads[variant.id] = nil
        refreshInstalled()
        record(failure, of: variant, refusedStored: refusedStored)
    }

    private func requireIdle() throws {
        guard !isJobRunning else { throw SettingsError.jobRunning }
        guard downloads.isEmpty else { throw SettingsError.downloading }
    }

    private func updateAvailability() {
        studio.setAvailability(Dictionary(uniqueKeysWithValues: AppFeature.allCases.map { ($0, availability(of: $0)) }))
        studio.setExtendSide(WorkSizes.maxSide(tier: tier, kind: .extend, style: .defaultStyle) ?? studio.extendSide)
        studio.setSteeredStyles(FeatureAvailability.steeredStyles(tier: tier, installed: Set(installed.map(\.id)),
                                                                  catalog: catalog))
    }

    /// The model's files are all in place but not all checked (a cancelled check): it needs `checkModels`, not a
    /// download.
    public func needsCheck(_ variant: ModelVariant) -> Bool {
        store.isPresent(variant, in: catalog) && !store.isInstalled(variant, in: catalog)
    }

    /// Some model files are in place but unchecked (a cancelled check): `checkModels` may turn features on.
    public var hasUncheckedModels: Bool {
        !store.uncheckedComponents(in: catalog).isEmpty
    }

    /// Hashes the models folder's files that have no matching verified stamp (a folder adopted in Settings or at
    /// launch, an earlier version's markers, a file changed since its check), through the studio so the window shows
    /// "Checking models…" with Cancel. Nothing starts when every file is stamped, or while a job or check runs. Runs at
    /// launch and when the models folder changes; after a cancelled check, the models it didn't finish stay off
    /// (greyed out) until it runs again: at the next launch, or from Check models in the studio's banner. Not while a
    /// model downloads either: the downloader writes into the folder being checked.
    public func checkModels() {
        guard !isBusy else { return }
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
}

extension AppServices {
    private func rebuildRunner() {
        slot.runner = JobRunner(catalog: catalog, memory: memory, chosenTier: workingTierChoice, store: store,
                                engine: engine, upscaler: upscaler, segmenter: segmenter, inpainter: inpainter,
                                outputFolder: settings.outputFolder, history: history, provenanceKeys: provenanceKeys)
    }
}

extension AppServices {
    /// Settings → General → Adult content. Turning it off hides Z-Image's row and the Adult styles, stops a Z-Image
    /// download (what it fetched stays) and frees Z-Image's kept model; the studio falls back to the default style.
    public func setAdultContent(_ isOn: Bool) {
        settings.adultContent = isOn
        studio.setAdultContent(isOn)
        guard !isOn else { return }
        for (id, running) in downloadTasks where catalog.variant(id: id)?.isAdult == true { running.task.cancel() }
        let engine = engine, catalog = catalog
        Task {
            guard let held = await engine.heldModel(), catalog.variant(id: held.variantID)?.isAdult == true else { return }
            await engine.releaseMemory()
        }
    }
}
