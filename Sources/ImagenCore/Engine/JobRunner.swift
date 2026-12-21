import CoreGraphics
import Foundation

/// What the user asked for. `source` and `strokes` are for edits (Replace and Remove need both, Instruct needs
/// `source`); `aspect` and `references` are for Create. `removeTarget` names what Remove takes away (optional, see
/// `ProfilePreset.styledPrompt`). `seed` is random unless given (tests give one to be deterministic).
public struct JobRequest: Sendable {
    public var task: ImageTask
    /// The look, from the Style menu.
    public var style: Style
    public var prompt: String
    public var aspect: AspectRatio
    public var source: CGImage?
    public var strokes: [BrushStroke]
    public var removeTarget: String?
    /// Create only (edits ignore them): 0–3 reference images, in the order "image 1", "image 2"… The job scales its
    /// own copies, so changing the list after the job starts changes nothing for it.
    public var references: [CGImage]
    /// The user's text before ✨ Improve rewrote it into `prompt` (kept in the history); nil when not improved.
    public var originalPrompt: String?
    public var seed: UInt64?

    public init(task: ImageTask, style: Style, prompt: String, aspect: AspectRatio = .square, source: CGImage? = nil,
                strokes: [BrushStroke] = [], removeTarget: String? = nil, references: [CGImage] = [],
                originalPrompt: String? = nil, seed: UInt64? = nil) {
        self.task = task
        self.style = style
        self.prompt = prompt
        self.aspect = aspect
        self.source = source
        self.strokes = strokes
        self.removeTarget = removeTarget
        self.references = references
        self.originalPrompt = originalPrompt
        self.seed = seed
    }

    /// Reference images count for Create only.
    var usedReferences: [CGImage] { task == .create ? references : [] }

    /// The kind of model work, which decides the memory peak: Remove with an object name is an instruct edit of the
    /// crop (see `EditInput`), Create with references is reference work, every other task its own kind.
    public var workKind: WorkKind {
        if task == .remove && ProfilePreset.removeInstructionTarget(removeTarget) != nil { return .instruct }
        if !usedReferences.isEmpty { return .reference }
        return task.workKind
    }
}

/// What a running job reports, in order.
public enum JobEvent: Sendable, Equatable {
    /// Model files already in place are hashed before they count (a models folder from elsewhere, an earlier version's
    /// files, or a file changed since it was checked): the fraction of their bytes hashed.
    case checking(Double)
    /// The memory guard chose a smaller size or variant. Both plans are written `<variant id>@<side>`, e.g.
    /// `flux2-klein-4b-q8@1024`; `from` is what the tier would have used.
    case steppedDown(to: String, from: String) // swiftlint:disable:this identifier_name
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
    /// No installed model does this (or the one chosen failed its check). The studio greys such features out, and
    /// models download only from Settings → Models or the studio's banner, so this is a safety net.
    case modelMissing
    case engine(String)
    /// The model's patch could not be blended back into the image.
    case composite
    /// The image could not be written.
    case save(String)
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
/// scale for edits) → engine → blend back at full resolution → PNG → history. A job never downloads anything.
public actor JobRunner {
    private let catalog: ModelCatalog
    private let memory: MemoryProbe
    /// The tier chosen in Settings (or for a test); nil works at this Mac's own.
    private let chosenTier: MemoryTier?
    let store: ModelStore
    let engine: ImageEngine
    private let outputFolder: URL
    private let history: HistoryStore
    private let faceDetector: @Sendable (CGImage) async -> Bool

    /// `faceDetector` tells whether a reference shows a face (tests give a fixed answer).
    public init(catalog: ModelCatalog, memory: MemoryProbe, chosenTier: MemoryTier?, store: ModelStore,
                engine: ImageEngine, outputFolder: URL, history: HistoryStore,
                faceDetector: @escaping @Sendable (CGImage) async -> Bool = { await FaceDetector.containsFace($0) }) {
        self.catalog = catalog
        self.memory = memory
        self.chosenTier = chosenTier
        self.store = store
        self.engine = engine
        self.outputFolder = outputFolder
        self.history = history
        self.faceDetector = faceDetector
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
        let referenced = request.usedReferences
        guard referenced.count <= ReferenceScaling.maxCount else {
            throw JobError.tooManyReferences(max: ReferenceScaling.maxCount)
        }
        let prompt = try ProfilePreset.styledPrompt(request.prompt, style: request.style, task: request.task,
                                                    removeTarget: request.removeTarget,
                                                    hasReferences: !referenced.isEmpty)
        let references = try await Self.offActor { referenced.map { ReferenceScaling.scaled($0) } }
        try await checkLimits(request, references: references)
        let edit = try await Self.offActor { try EditInput(request) }
        let plan = try await choosePlan(style: request.style, task: request.task, kind: request.workKind, events: events)

        let seed = request.seed ?? UInt64.random(in: .min ... .max)
        let work = try await Self.offActor {
            try edit?.engineWork(side: plan.side) ?? .create(request.aspect.size(side: plan.side), references: references)
        }
        let engineRequest = EngineRequest(variant: plan.variant, modelDirectory: store.root, input: work.input,
                                          prompt: prompt, width: work.width, height: work.height,
                                          steps: plan.variant.defaultSteps, seed: seed)
        let output = try await generate(engineRequest, events: events)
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

    /// The owner's content limits, before anything loads: faces are looked for only when there are references.
    private func checkLimits(_ request: JobRequest, references: [CGImage]) async throws {
        let hasFace = await anyFace(in: references)
        try Task.checkCancellation()
        try Self.requireAllowed([request.prompt, request.removeTarget ?? ""].joined(separator: " "), hasFace: hasFace)
    }

    func anyFace(in references: [CGImage]) async -> Bool {
        for reference in references where await faceDetector(reference) { return true }
        return false
    }

    static func requireAllowed(_ text: String, hasFace: Bool) throws {
        if case let .refused(reason) = ContentLimits.check(prompt: text, referencesHaveFace: hasFace) {
            throw JobError.contentRefused(reason)
        }
    }

    /// Selects among the models whose files are all in place (verified or not), lets the memory guard decide, and
    /// checks the chosen model's unchecked files. A model that fails (or is no longer installed) gives way once to the
    /// other installed models.
    func choosePlan(style: Style, task: ImageTask, kind: WorkKind,
                    events: @escaping @Sendable (JobEvent) -> Void) async throws -> LoadPlan {
        let tier = MemoryTier.effective(physical: .tier(forPhysicalMemory: memory.physicalMemory), chosen: chosenTier)
        var excluded = Set<String>()
        while true {
            let present = Set(catalog.variants.filter { store.isPresent($0, in: catalog) }.map(\.id)).subtracting(excluded)
            let selection = try ModelSelector.select(style: style, task: task, kind: kind,
                                                     tier: tier, catalog: catalog, installed: present)
            let plan = try await decide(selection, events: events)
            if try await verify(plan.variant, events: events) { return plan }
            guard excluded.isEmpty else { throw JobError.modelMissing }
            excluded.insert(plan.variant.id)
        }
    }

    /// Reads free memory right before deciding, so the decision reflects the moment the model would load.
    private func decide(_ selection: Selection, events: @Sendable (JobEvent) -> Void) async throws -> LoadPlan {
        switch await guarded(selection) {
        case let .load(plan):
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

    /// The guard's decision on the memory free now. The engine may still hold the previous job's model (the peaks
    /// are for a fresh load and already count the weights), so when the preferred plan doesn't fit, the engine
    /// releases it (after any run in progress, a cancelled one's unload included) and the guard decides again.
    private func guarded(_ selection: Selection) async -> MemoryDecision {
        let decision = MemoryGuard.decide(selection, availableBytes: Int64(clamping: memory.availableMemory()))
        if case .load = decision { return decision }
        await engine.releaseMemory()
        return MemoryGuard.decide(selection, availableBytes: Int64(clamping: memory.availableMemory()))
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

    private func generate(_ request: EngineRequest, events: @Sendable (JobEvent) -> Void) async throws -> CGImage {
        do {
            return try await engine.run(request) { events(.generating($0)) }
        } catch {
            if error is CancellationError || Task.isCancelled { throw JobError.cancelled }
            throw JobError.engine(Self.message(error))
        }
    }

    private func save(_ image: CGImage, request: JobRequest, references: [CGImage], variant: ModelVariant,
                      seed: UInt64) async throws -> JobResult {
        let date = Date()
        var metadata = [
            "prompt": request.prompt, "style": request.style.recordedName,
            "task": request.task.rawValue,
            "variant": variant.id, "seed": String(seed), "size": "\(image.width)x\(image.height)",
        ]
        if !references.isEmpty { metadata["references"] = String(references.count) }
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
                                              originalPrompt: request.originalPrompt),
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

/// The image an edit starts from, and for Replace and Remove the mask over it.
private struct EditInput {
    let source: CGImage
    let mask: CGImage?
    /// Remove with an object name: the crop is edited by instruction instead of inpainted, then blended back alike.
    let instructOnCrop: Bool

    /// Nil for Create. Checks the source and renders the mask before anything is downloaded or loaded.
    init?(_ request: JobRequest) throws {
        guard request.task != .create else { return nil }
        guard let source = request.source else { throw JobError.missingSource }
        // Too little image to edit sensibly (the model needs at least 256 px, so smaller crops are scaled up, but not from nothing).
        guard source.width >= Compositor.minimumSourceSide, source.height >= Compositor.minimumSourceSide else {
            throw JobError.imageTooSmall
        }
        self.source = source
        instructOnCrop = request.task == .remove && request.workKind == .instruct
        mask = request.task == .instruct ? nil
            : try Mask.render(request.strokes, size: CGSize(width: source.width, height: source.height))
    }

    /// Throws `CompositeError.failed` if the source or mask can't be cropped or scaled.
    func engineWork(side: Int) throws -> EngineWork {
        let imageSize = CGSize(width: source.width, height: source.height)
        guard let mask else {
            // Instruct: the whole image within a side² pixel budget; the result is saved at that size.
            // An image under 256 px on a side is generated, and saved, scaled up to 256 on its short side.
            guard let size = Compositor.upscaledForModel(Compositor.modelSize(for: imageSize, side: side), side: side) else {
                throw JobError.sizeUnavailable
            }
            guard let scaled = Scaler.rgba(source, size: size) else { throw CompositeError.failed }
            return EngineWork(input: .instruct(image: scaled), size: size) { $0 }
        }
        // Replace and Remove: the crop around the mask at the model size; the patch is blended back at full size.
        guard let bounds = Mask.bounds(of: mask) else { throw MaskError.empty }
        let crop = Compositor.cropRect(maskBounds: bounds, imageSize: imageSize)
        // A crop under 256 px is scaled up for the model; the patch is scaled back down to the crop when blended.
        guard let size = Compositor.upscaledForModel(Compositor.modelSize(for: crop.size, side: side), side: side) else {
            throw JobError.areaTooThin
        }
        guard let image = source.cropping(to: crop).flatMap({ Scaler.rgba($0, size: size) }),
              let cropMask = mask.cropping(to: crop).flatMap({ Scaler.grey($0, size: size) }) else {
            throw CompositeError.failed
        }
        let feather = max(4, 0.02 * min(crop.width, crop.height))
        let input: EngineInput = instructOnCrop ? .instruct(image: image) : .inpaint(image: image, mask: cropMask)
        return EngineWork(input: input, size: size) { [source] patch in
            try Compositor.blend(original: source, patch: patch, at: crop, mask: mask, featherPixels: feather)
        }
    }
}

/// The engine's input and size, and what turns its output into the image to save.
private struct EngineWork {
    let input: EngineInput
    let width: Int
    let height: Int
    let finish: (CGImage) throws -> CGImage

    init(input: EngineInput, size: CGSize, finish: @escaping (CGImage) throws -> CGImage) {
        self.input = input
        width = Int(size.width)
        height = Int(size.height)
        self.finish = finish
    }

    /// Create, from text alone or guided by the (already scaled) reference images.
    static func create(_ size: (width: Int, height: Int), references: [CGImage] = []) -> EngineWork {
        EngineWork(input: references.isEmpty ? .text : .reference(images: references),
                   size: CGSize(width: size.width, height: size.height)) { $0 }
    }
}
