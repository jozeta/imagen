import CoreGraphics
import Foundation

/// What a running job reports, in order.
public enum JobEvent: Sendable, Equatable {
    /// Model files already in place are hashed before they count (a models folder from elsewhere, an earlier version's
    /// files, or a file changed since it was checked): the fraction of their bytes hashed.
    case checking(Double)
    /// The memory guard chose a smaller size or variant. Both plans are written `<variant id>@<side>`, e.g.
    /// `flux2-klein-4b-q8@1024`; `from` is what the tier would have used.
    case steppedDown(to: String, from: String) // swiftlint:disable:this identifier_name
    /// The model works at most at `side` for this work (no larger size is measured), below the tier's size; not a
    /// step-down for memory.
    case largestSize(side: Int)
    case generating(Double)
    case finished(URL)
}

public enum JobError: Error, Equatable {
    case prompt(PromptError)
    case selection(SelectionError)
    case memory(neededBytes: Int64, availableBytes: Int64)
    /// No size of this work was measured for this Mac's models, so the memory guard can't judge it.
    case sizeUnavailable
    /// The image to edit is under `Compositor.minimumSourceSide` pixels on a side.
    case imageTooSmall
    /// The area to edit is so long and thin that scaling its short side up for the model exceeds the pixel budget.
    case areaTooThin
    case mask(MaskError)
    /// An edit was asked for without an image to edit.
    case missingSource
    /// More reference images than the model takes.
    case tooManyReferences(max: Int)
    /// The prompt is outside the content limits (`ContentLimits`); nothing was started.
    case contentRefused(ContentLimits.Reason)
    /// An Adult style with reference images or an edit: Adult styles make images from text only (Z-Image).
    case adultTextOnly
    /// No installed model does this (or the one chosen failed its check). The studio greys such features out, and
    /// models download only from Settings → Models or the studio's banner, so this is a safety net.
    case modelMissing
    case engine(String)
    /// The model's patch could not be blended back into the image.
    case composite
    /// The Extend layout can't be used on this image at any size the job could work at (layout nil: none was given).
    case layoutUnavailable(ExtendLayout?, ExtendUnavailable)
    /// Upscale: the result would be over `OutputLimits.maxPixels` at this factor.
    case upscaleTooLarge(UpscaleFactor)
    /// Upscale was asked for without a factor.
    case missingUpscaleFactor
    /// The image could not be written.
    case save(String)
    /// The task isn't a job (`select`: click-to-select runs through `JobRunner.select`).
    case unsupportedTask(ImageTask)
    case cancelled
}

/// Why a saved image isn't in the history.
public enum HistoryProblem: Sendable, Equatable {
    /// The history file (the URL) can't be read or replaced this session (`HistoryError.readOnly`).
    case readOnly(URL)
    /// Writing the history failed for another reason.
    case notAdded
}

/// A finished job: the saved PNG, and why it is missing from the history if it is.
public struct JobResult: Sendable, Equatable {
    public let file: URL
    public let historyProblem: HistoryProblem?

    public init(file: URL, historyProblem: HistoryProblem? = nil) {
        self.file = file
        self.historyProblem = historyProblem
    }
}

/// Runs one job end to end: styled prompt → references scaled and the content limits checked → model selection among
/// the installed models → memory guard → check of files changed since they were verified → engine input (crop and
/// scale for edits, the canvas and mask for Extend) → engine (two runs for Zoom out) → blend back at full resolution →
/// PNG → history. Upscale skips the prompt and the FLUX steps and runs the upscaler on the whole image
/// (`JobRunner+Upscale`). A job never downloads anything.
public actor JobRunner {
    private let catalog: ModelCatalog
    private let memory: MemoryProbe
    /// The tier chosen in Settings (or for a test); nil works at this Mac's own.
    private let chosenTier: MemoryTier?
    let store: ModelStore
    let engine: ImageEngine
    let upscaler: UpscaleEngine
    let segmenter: SegmentEngine
    private let outputFolder: URL
    private let history: HistoryStore
    let faceDetector: @Sendable (CGImage) async -> Bool
    let objectNamer: @Sendable (CGImage, CGRect) async -> String
    /// This Mac's provenance key; nil stamps nothing and proves nothing (the face rule then always applies).
    let provenanceKeys: ProvenanceKeyStore?

    /// `faceDetector` tells whether a reference shows a face, `objectNamer` what to remove from an image's brushed area
    /// (tests give fixed answers).
    public init(catalog: ModelCatalog, memory: MemoryProbe, chosenTier: MemoryTier?, store: ModelStore,
                engine: ImageEngine, upscaler: UpscaleEngine, segmenter: SegmentEngine, outputFolder: URL,
                history: HistoryStore,
                faceDetector: @escaping @Sendable (CGImage) async -> Bool = { await FaceDetector.containsFace($0) },
                objectNamer: @escaping @Sendable (CGImage, CGRect) async -> String = { await ObjectNamer.name(in: $0, brushed: $1) },
                provenanceKeys: ProvenanceKeyStore? = nil) {
        self.catalog = catalog
        self.memory = memory
        self.chosenTier = chosenTier
        self.store = store
        self.engine = engine
        self.upscaler = upscaler
        self.segmenter = segmenter
        self.outputFolder = outputFolder
        self.history = history
        self.faceDetector = faceDetector
        self.objectNamer = objectNamer
        self.provenanceKeys = provenanceKeys
    }

    /// Returns the saved PNG; a history that can't be written doesn't fail the job (the image is kept and the result
    /// says why it isn't in the history). Cancelling the calling Task throws `JobError.cancelled` and writes nothing.
    /// Every failure is a `JobError`.
    public func run(_ request: JobRequest, events: @escaping @Sendable (JobEvent) -> Void) async throws -> JobResult {
        do {
            return try await perform(request, events: events)
        } catch let error as JobError {
            throw error
        } catch is CancellationError {
            throw JobError.cancelled
        } catch let error as PromptError {
            throw JobError.prompt(error)
        } catch SelectionError.notInstalled {
            throw JobError.modelMissing
        } catch let error as SelectionError {
            throw JobError.selection(error)
        } catch let error as MaskError {
            throw JobError.mask(error)
        } catch is CompositeError {
            throw JobError.composite
        } catch {
            throw JobError.engine(Self.message(error))
        }
    }

    /// Runs image work (rendering the mask, cropping, blending, pixelating: seconds on a big photo) on a background
    /// thread so the actor stays free to answer other calls. Cancellation is checked before it starts and after it ends,
    /// and cancelling the job cancels the work in flight.
    static func offActor<T>(_ work: @escaping () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let task = Task.detached(priority: .userInitiated) { try work() }
        let value = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        try Task.checkCancellation()
        return value
    }

    static func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }

    private func perform(_ request: JobRequest, events: @escaping @Sendable (JobEvent) -> Void) async throws -> JobResult {
        if request.task == .select { throw JobError.unsupportedTask(.select) }
        let request = try await proven(request)
        if request.task == .upscale { return try await performUpscale(request, events: events) }
        let referenced = request.usedReferences
        try Self.checkInputs(request)
        var prompt = try ProfilePreset.styledPrompt(request.prompt, style: request.style, task: request.task,
                                                    removeTarget: request.removeTarget,
                                                    hasReferences: !referenced.isEmpty)
        let references = try await Self.offActor { referenced.map { ReferenceScaling.scaled($0) } }
        try await checkLimits(request, references: references)
        let edit = try await Self.offActor { try EditInput(request) }
        if let named = try await removePrompt(request, references: references, edit: edit) { prompt = named }
        let plan = try await choosePlan(style: request.style, task: request.task, kind: request.workKind,
                                        sideCheck: edit?.layoutCheck, events: events)

        let seed = request.seed ?? UInt64.random(in: .min ... .max)
        let work = try await Self.offActor {
            try edit?.engineWork(side: plan.side, seed: seed)
                ?? .create(request.aspect.size(side: plan.side), references: references)
        }
        let output = try await generate(work, variant: plan.variant, prompt: prompt, seed: seed, events: events)
        let pixelate = PixelArt.applies(style: request.style, task: request.task)
        let image = try await Self.offActor {
            let finished = try work.finish(output)
            return pixelate ? PixelArt.pixelate(finished, factor: PixelArt.factor(width: finished.width, height: finished.height))
                : finished
        }
        let result = try await save(image, request: request, references: references, variant: plan.variant, seed: seed)
        events(.finished(result.file))
        return result
    }

    /// Selects among the models whose files are all in place (verified or not), lets the memory guard decide, and
    /// checks the chosen model's unchecked files. A model that fails (or is no longer installed) gives way once to the
    /// other installed models. `sideCheck` (Extend) throws when the work can't be done at a side: the guard skips such
    /// sides, and when the tier's own side (the largest) fails, nothing smaller can work either, so its error stands.
    func choosePlan(style: Style, task: ImageTask, kind: WorkKind, improving: WorkKind = .create,
                    sideCheck: (@Sendable (Int) throws -> Void)? = nil,
                    events: @escaping @Sendable (JobEvent) -> Void) async throws -> LoadPlan {
        let tier = MemoryTier.effective(physical: .tier(forPhysicalMemory: memory.physicalMemory), chosen: chosenTier)
        var excluded = Set<String>()
        while true {
            let present = Set(catalog.variants.filter { store.isPresent($0, in: catalog) }.map(\.id)).subtracting(excluded)
            let selection = try ModelSelector.select(style: style, task: task, kind: kind, improving: improving,
                                                     tier: tier, catalog: catalog, installed: present)
            try sideCheck?(selection.maxSide)
            let allows: @Sendable (Int) -> Bool = { side in
                guard let sideCheck else { return true }
                return (try? sideCheck(side)) != nil
            }
            let plan = try await decide(selection, allows: allows, events: events)
            if try await verify(plan.variant, events: events) { return plan }
            guard excluded.isEmpty else { throw JobError.modelMissing }
            excluded.insert(plan.variant.id)
        }
    }

    /// Reads free memory right before deciding, so the decision reflects the moment the model would load.
    private func decide(_ selection: Selection, allows: @escaping @Sendable (Int) -> Bool,
                        events: @Sendable (JobEvent) -> Void) async throws -> LoadPlan {
        switch try await guarded(selection, allows: allows) {
        case let .load(plan):
            return plan
        case let .largestMeasured(plan):
            events(.largestSize(side: plan.side))
            return plan
        case let .steppedDown(plan, from):
            events(.steppedDown(to: Self.label(plan), from: Self.label(from)))
            return plan
        case let .refuse(needed, available):
            throw JobError.memory(neededBytes: needed, availableBytes: available)
        case .unmeasured:
            throw JobError.sizeUnavailable
        }
    }

    private static func label(_ plan: LoadPlan) -> String {
        "\(plan.variant.id)@\(plan.side)"
    }

    /// The guard's decision on the memory free once the engine is idle: `heldModel()` answers only after a run in
    /// progress, a cancelled one's unload included, so memory is read after it. The engine may still hold the previous
    /// job's model (the peaks are for a fresh load and already count the weights), so when freeing it is worth it
    /// (`worthReleasing`) the engine releases it and the guard decides again. The upscaler's and the segmenter's kept
    /// models (small, and not reported) are released whenever the decision doesn't fit as it stands.
    ///
    /// A click (`.select`) never throws FLUX's kept model away unless it must: FLUX's model and the upscaler's are freed
    /// only when the click doesn't fit as it stands (the segmenter keeps its own, which the click reuses).
    ///
    /// Every other job and ✨ Improve first waits for the segmenter to be idle: a warm-up or click in progress (cancelled
    /// or not, Core ML runs on) returns before FLUX loads or free memory is read. Work cancelled while it waited (for
    /// SAM or for FLUX's answer) throws `CancellationError` and frees nothing; cancelled while a model is being freed, it
    /// frees no more (Stop mid-way keeps the segmenter's model, so the next click needs no reload).
    private func guarded(_ selection: Selection, allows: @escaping @Sendable (Int) -> Bool) async throws
        -> MemoryDecision {
        if selection.kind == .select { return try await guardedClick(selection, allows: allows) }
        await segmenter.waitUntilIdle()
        try Task.checkCancellation()
        let held = await engine.heldModel()
        try Task.checkCancellation()
        let available = Int64(clamping: memory.availableMemory())
        let decision = MemoryGuard.decide(selection, availableBytes: available, allows: allows)
        let releaseEngine = held.map {
            worthReleasing($0, decision: decision, selection: selection, available: available, allows: allows)
        } ?? false
        let releaseOthers = !Self.fits(decision)
        guard releaseEngine || releaseOthers else { return decision }
        if releaseEngine {
            await engine.releaseMemory()
            try Task.checkCancellation()
        }
        if releaseOthers {
            await upscaler.releaseMemory()
            try Task.checkCancellation()
            await segmenter.releaseMemory()
            try Task.checkCancellation()
        }
        return MemoryGuard.decide(selection, availableBytes: Int64(clamping: memory.availableMemory()), allows: allows)
    }

    /// A click decides on the free memory first: one that fits leaves FLUX alone and never asks it what it holds (that
    /// answer waits for a run in progress, a whole Create). Only a click that doesn't fit waits for FLUX's answer, frees
    /// its kept model and the upscaler's, and decides again. The segmenter keeps its own.
    private func guardedClick(_ selection: Selection, allows: @escaping @Sendable (Int) -> Bool) async throws
        -> MemoryDecision {
        let decision = MemoryGuard.decide(selection, availableBytes: Int64(clamping: memory.availableMemory()),
                                          allows: allows)
        guard !Self.fits(decision) else { return decision }
        let held = await engine.heldModel()
        try Task.checkCancellation()
        if held != nil {
            await engine.releaseMemory()
            try Task.checkCancellation()
        }
        await upscaler.releaseMemory()
        try Task.checkCancellation()
        return MemoryGuard.decide(selection, availableBytes: Int64(clamping: memory.availableMemory()), allows: allows)
    }

    /// The decision loads the preferred plan as it stands (nothing to free for it).
    private static func fits(_ decision: MemoryDecision) -> Bool {
        switch decision {
        case .load, .largestMeasured: return true
        case .steppedDown, .refuse, .unmeasured: return false
        }
    }

    /// Whether to free the held model before the job: when the decision doesn't reuse it (no plan, another variant or
    /// another models folder), since it would be unloaded before the load anyway and the guard should judge the memory
    /// without it; or when the guard, given its memory back, would make a better plan (another variant, a larger size,
    /// or a load instead of a refusal). A held model the job reuses as decided stays: releasing it costs a reload.
    private func worthReleasing(_ held: HeldModel, decision: MemoryDecision, selection: Selection, available: Int64,
                                allows: (Int) -> Bool) -> Bool {
        guard let plan = decision.plan, held.isModel(plan.variant.id, in: store.root) else { return true }
        let better = MemoryGuard.decide(selection, availableBytes: available + held.bytes, allows: allows)
        return better.plan != plan
    }

    /// Hashes the variant's files that are in place but unchecked (changed since they were verified, or from an
    /// earlier version or another folder). False when the model isn't installed afterwards: a file failed its check,
    /// or went missing since the selection (a shared part being downloaded again).
    private func verify(_ variant: ModelVariant, events: @escaping @Sendable (JobEvent) -> Void) async throws -> Bool {
        let unchecked = store.uncheckedComponents(of: variant, in: catalog)
        guard !unchecked.isEmpty else { return store.isInstalled(variant, in: catalog) }
        _ = try await ModelCheck.run(unchecked, in: store) { events(.checking($0)) }
        // The check is over: the job goes on to the model load, not "Checking".
        events(.generating(0))
        return store.isInstalled(variant, in: catalog)
    }

    /// Runs the work's engine runs in order, each built from the previous one's output, under the one plan; progress
    /// is shared evenly between them (0–0.5–1 for two), so it never goes back. Returns the last run's output.
    private func generate(_ work: EngineWork, variant: ModelVariant, prompt: String, seed: UInt64,
                          events: @escaping @Sendable (JobEvent) -> Void) async throws -> CGImage {
        var output: CGImage?
        let count = Double(work.runs.count)
        for (index, run) in work.runs.enumerated() {
            let previous = output
            let input = try await Self.offActor { try run.input(previous) }
            let request = EngineRequest(variant: variant, modelDirectory: store.root, input: input, prompt: prompt,
                                        width: run.width, height: run.height, steps: variant.defaultSteps, seed: seed)
            let done = Double(index)
            output = try await generate(request) { events(.generating((done + $0) / count)) }
        }
        guard let output else { throw CompositeError.failed }
        return output
    }

    private func generate(_ request: EngineRequest, progress: @Sendable (Double) -> Void) async throws -> CGImage {
        do {
            return try await engine.run(request, progress: progress)
        } catch {
            if error is CancellationError || Task.isCancelled { throw JobError.cancelled }
            if (error as? EngineFailure)?.isModelMissing == true { throw JobError.modelMissing }
            throw JobError.engine(Self.message(error))
        }
    }

    /// Saves the PNG and adds it to the history. Upscale's PNG has no prompt, style or seed (it has none), but its
    /// factor.
    func save(_ image: CGImage, request: JobRequest, references: [CGImage], variant: ModelVariant,
              seed: UInt64) async throws -> JobResult {
        let date = Date()
        var metadata = ["task": request.task.rawValue, "variant": variant.id, "size": "\(image.width)x\(image.height)"]
        let factor = request.task == .upscale ? request.upscaleFactor : nil
        if let factor {
            metadata["factor"] = String(factor.rawValue)
        } else {
            metadata["prompt"] = request.prompt
            metadata["style"] = request.style.recordedName
            metadata["seed"] = String(seed)
        }
        if !references.isEmpty { metadata["references"] = String(references.count) }
        if let stamp = try await provenanceStamp(image, request: request) { metadata[ProvenanceStamp.metadataKey] = stamp }
        if request.task == .extend, let layout = request.layout { metadata["layout"] = layout.rawValue }
        let url: URL
        do {
            url = try ImageExporter.savePNG(image, to: outputFolder, date: date, metadata: metadata)
        } catch {
            throw JobError.save(error.localizedDescription)
        }
        do {
            try await history.add(HistoryItem(file: url, date: date, task: request.task, style: request.style,
                                              prompt: request.prompt, variantID: variant.id, seed: seed,
                                              width: image.width, height: image.height,
                                              originalPrompt: request.originalPrompt,
                                              layout: request.task == .extend ? request.layout : nil,
                                              upscaleFactor: factor),
                                  references: references)
        } catch HistoryError.readOnly(let file) {
            // The image is the user's work and is kept; only the history misses it.
            return JobResult(file: url, historyProblem: .readOnly(file))
        } catch {
            return JobResult(file: url, historyProblem: .notAdded)
        }
        return JobResult(file: url)
    }
}
