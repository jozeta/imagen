import CoreGraphics
import Foundation
import Observation
import os

/// What the window shows and does: the user's choices, the image being edited and its mask, the running job's phase,
/// which features the installed models allow, and the history. The views only read this and call its methods; jobs run off the main actor
/// through `run`, and images open off it too. Its types and the app's initializer are in `StudioState+Types`; reference
/// images in `StudioState+References`, ✨ Improve prompt in `StudioState+Improve`. One thing runs at a time: a job, a
/// models check or an Improve (the runner is re-entrant, so the studio keeps them apart).
@MainActor @Observable public final class StudioState {
    public var mode: Mode = .create
    /// The chosen look, from the one Style menu; Create, Replace and Instruct use it.
    public var style: Style = .defaultStyle {
        didSet { if style != oldValue { onChoiceChange?(style) } }
    }
    /// Told the new style whenever it changes (the app saves it).
    @ObservationIgnored public var onChoiceChange: ((Style) -> Void)?
    /// Called synchronously when a job's task is created, before it runs a line (the app counts the job as live).
    @ObservationIgnored public var onJobStart: (() -> Void)?
    public var aspect: AspectRatio = .square
    /// Create's description.
    public var prompt = "" {
        didSet {
            guard prompt != oldValue else { return }
            improveMessage = nil
            // Only an untouched improvement keeps the user's own text (⌘Z, and the history's originalPrompt).
            if let improvement, prompt != improvement.improved { self.improvement = nil }
        }
    }
    public private(set) var phase: Phase = .idle
    /// Newest first.
    public private(set) var history: [HistoryItem] = []
    /// Which features the installed models allow (`AppServices` keeps it current). A feature not listed counts as
    /// available.
    public private(set) var availability: [AppFeature: FeatureAvailability] = [:]
    /// The memory guard made the running (or last) job smaller than this Mac's usual size.
    public private(set) var steppedDown = false
    /// The running (or last) job worked at the model's largest measured size for it, below this Mac's usual size.
    public private(set) var largestSide: Int?
    /// The last job's image was saved but isn't in the history: where it is, and why (see `historyNote(_:savedIn:)`).
    public private(set) var historyNote: String?
    /// The description of the image on the canvas (for its accessibility label).
    public private(set) var shownPrompt = ""

    // MARK: References and Improve

    /// Generate Image's reference images, in order ("image 1", "image 2"…); at most `ReferenceScaling.maxCount`.
    public internal(set) var references: [ReferenceImage] = []
    /// Why the last files added didn't all become references; nil when they did.
    public internal(set) var referenceMessage: String?
    /// Files are being opened as references.
    public var isAddingReferences: Bool { addingReferences > 0 }
    var addingReferences = 0
    /// Bumped when the whole list is replaced ("Use again"), so an older add's late result is dropped.
    var referenceGeneration = 0
    /// ✨ Improve is rewriting the prompt.
    public internal(set) var isImproving = false
    /// Why the last Improve didn't change the prompt; cleared when the prompt changes.
    public internal(set) var improveMessage: String?
    /// The last improvement (one level of ⌘Z), and the user's own text the history keeps with an improved prompt.
    var improvement: Improvement?
    /// The running Improve: its ID (late text from a stopped one is ignored), task, the user's text and stop flag.
    var improveID: UUID?
    var improveTask: Task<Void, Never>?
    var improveOriginal = ""
    var improveStop: OSAllocatedUnfairLock<Bool>?
    let improveRun: Improve?
    /// The file of a history item's reference copy (nil for a name that isn't one).
    let referenceURL: @Sendable (String) -> URL?

    // MARK: Edit

    /// Replace, Remove, Instruct, Extend or Upscale (Create is not an edit).
    public var editTask: ImageTask = .replace { didSet { if editTask != oldValue { warmUpSelection() } } }
    /// Extend's layout: one the opened image allows at `extendSide` (`chooseExtendLayout`), nil when none does.
    public internal(set) var extendLayout: ExtendLayout?
    /// The work size Extend's layouts are judged at: the tier's edit size (`AppServices` keeps it current).
    public internal(set) var extendSide = 1024
    /// Upscale's factor: one the opened image allows (`chooseUpscaleFactor`), nil when none does.
    public internal(set) var upscaleFactor: UpscaleFactor?
    /// What goes in the mask (Replace) or the instruction (Instruct).
    public var editPrompt = ""
    /// What Remove takes away (optional).
    public var removeTarget = ""
    /// The image being edited, full size.
    public internal(set) var source: CGImage?
    /// The opened file's name (for the canvas's accessibility label).
    public internal(set) var sourceName = ""
    public private(set) var isOpening = false
    /// The mask, in image pixels, in the order made: brush strokes and selected regions.
    public internal(set) var maskLayers: [MaskLayer] = []
    /// The mask's brush strokes, in order (the brush overlay draws them).
    public var strokes: [BrushStroke] { maskLayers.compactMap(\.stroke) }
    public var erasing = false
    /// In image pixels, held within `brushRadii`.
    public var brushRadius: CGFloat {
        get { radius }
        set { radius = min(max(newValue, Self.brushRadii.lowerBound), Self.brushRadii.upperBound) }
    }
    /// A finished edit, shown until the user keeps it (`useResultAsSource`) or goes back (`discardEditResult`).
    public private(set) var editResult: URL?

    // MARK: Mask undo and click-to-select (`StudioState+Mask`, `StudioState+Select`)
    /// Every mask change's earlier layers, oldest first, at most `maskUndoLimit`; emptied by an open.
    var maskUndo: [(layers: [MaskLayer], change: MaskChange)] = []
    /// How Replace and Remove mark the mask (saved by the app, told through `onMaskToolChange`).
    public var maskTool: MaskTool = .brush { didSet { if maskTool != oldValue { onMaskToolChange?(maskTool); warmUpSelection() } } }
    /// Told the new tool, and that a click found the selection model missing (the app saves it, checks the models).
    @ObservationIgnored public var onMaskToolChange: ((MaskTool) -> Void)?
    @ObservationIgnored public var onSelectModelMissing: (() -> Void)?
    public internal(set) var isSelecting = false
    /// What the last click found or why it didn't (cleared by the next click and by an open), and what VoiceOver says.
    public internal(set) var selectMessage: String?
    public internal(set) var selectAnnouncement: String?
    /// The keyboard crosshair, in image pixels (nil until an arrow key shows it).
    public internal(set) var crosshair: CGPoint?
    /// Renewed by every open, so a click's late result for an earlier image is dropped.
    public internal(set) var imageKey = UUID()
    @ObservationIgnored var selectID: UUID?
    @ObservationIgnored var selectTask: Task<Void, Never>?
    var warmUpTask: Task<Void, Never>? // observed: `isPreparingSelection`
    @ObservationIgnored var warmedKey: UUID?
    @ObservationIgnored var warmUpID: UUID?
    let subjectPoint: @Sendable (CGImage) async -> CGPoint

    private var radius: CGFloat = 40
    private let run: Run
    /// Click-to-select (none: no clicks).
    let selectRun: Select?
    private let loadHistory: @Sendable () async -> [HistoryItem]
    /// Takes an item out of the history (`HistoryStore.remove(id:)`); its image file stays.
    private let removeHistory: @Sendable (UUID) async throws -> Void
    /// Moves an image file to the Trash (the user can put it back from Finder).
    private let trashFile: @Sendable (URL) throws -> Void
    let loadImage: @Sendable (URL) throws -> CGImage
    private var job: Task<Void, Never>?
    /// Identifies the current job, so a cancelled job's late events and result are ignored.
    private var jobID: UUID?
    /// Identifies the latest open, so an older, slower open can't replace a newer image.
    private var openID: UUID?
    /// A file asked to open while a job ran (from Finder or the command line); the newest opens when the job ends.
    private var pendingOpen: URL?

    /// `loadImage` opens a file to edit or a reference (tests can slow it down); `improve` runs ✨ Improve prompt
    /// (none: the button stays off); `referenceURL` finds a history item's reference copies (`HistoryStore.referenceURL`);
    /// `select` runs click-to-select (none: no clicks); `subjectPoint` finds Select subject's point; `removeHistory` and
    /// `trashFile` serve the history's Remove from History and Move to Trash.
    public init(run: @escaping Run, loadHistory: @escaping @Sendable () async -> [HistoryItem] = { [] },
                removeHistory: @escaping @Sendable (UUID) async throws -> Void = { _ in },
                trashFile: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0,
                                                                                                      resultingItemURL: nil) },
                loadImage: @escaping @Sendable (URL) throws -> CGImage = { try ImageLoader.load($0) },
                improve: Improve? = nil, referenceURL: @escaping @Sendable (String) -> URL? = { _ in nil },
                select: Select? = nil,
                subjectPoint: @escaping @Sendable (CGImage) async -> CGPoint = { await SubjectPoint.find(in: $0) }) {
        self.run = run
        self.loadHistory = loadHistory
        self.removeHistory = removeHistory
        self.trashFile = trashFile
        self.loadImage = loadImage
        improveRun = improve
        self.referenceURL = referenceURL
        selectRun = select
        self.subjectPoint = subjectPoint
    }

    public var isRunning: Bool { jobID != nil }

    public func refreshHistory() async {
        history = await loadHistory()
    }

    /// Takes a history item out of the strip and, with `trash`, moves its image to the Trash first (a file already gone
    /// is fine; one that can't be trashed keeps the item). An image shown from it leaves the canvas. Nothing changes
    /// while a job runs (it adds to the history when it ends).
    public func removeFromHistory(_ item: HistoryItem, trash: Bool) async {
        guard !isRunning else { return }
        if trash {
            do {
                try trashFile(item.file)
            } catch where (error as? CocoaError)?.code == .fileNoSuchFile {
                // Already gone: removing the item is all that's left.
            } catch {
                phase = .failed(Self.trashFailedMessage(item.file))
                return
            }
        }
        do {
            try await removeHistory(item.id)
        } catch {
            phase = .failed(Self.historyRemoveFailedMessage)
            return
        }
        history = await loadHistory()
        if phase == .done(item.file) { phase = .idle }
    }

    /// Starts a Create job with the current style, size and description; does nothing if `canGenerate` is false.
    public func generate() {
        guard canGenerate else { return }
        let original = improvement?.original
        start(JobRequest(task: .create, style: style, prompt: prompt, aspect: aspect, references: references.map(\.image),
                         originalPrompt: original), shownPrompt: prompt)
    }

    /// Starts the chosen edit on the open image; does nothing if `canEdit` is false. Replace and Remove without a painted
    /// mask show the mask message instead of running.
    public func edit() {
        guard canEdit, let source else { return }
        let task = editTask == .create ? .replace : editTask
        if task == .extend { return startExtend(source) }
        if task == .upscale { return startUpscale(source) }
        if task != .instruct, !maskLayers.contains(where: \.paints) {
            phase = .failed(Self.message(for: .mask(.empty)))
            return
        }
        let target = task == .remove ? ProfilePreset.removeInstructionTarget(removeTarget) : nil
        let request = JobRequest(task: task, style: style, prompt: task == .remove ? "" : editPrompt, source: source,
                                 maskLayers: task == .instruct ? [] : maskLayers, removeTarget: target)
        start(request, shownPrompt: task == .remove ? target.map { "Removed the \($0)" } ?? "Removed part of the image"
            : editPrompt)
    }

    /// Stops the running job and goes back to idle at once.
    public func cancel() {
        guard isRunning else { return }
        job?.cancel()
        steppedDown = false
        largestSide = nil
        phase = .idle
        endJob()
    }

    // MARK: - Opening

    /// Opens an image file to edit (from the Open panel, a drop, Finder or the command line) and switches to Edit.
    /// Loading happens off the main actor; failures show as the phase's message and keep the current image.
    /// While a job runs the file waits, and the newest one asked for opens when the job ends.
    public func open(_ url: URL) {
        guard !isRunning else {
            pendingOpen = url
            return
        }
        mode = .edit
        dismissMessage()
        let id = UUID()
        openID = id
        isOpening = true
        Task {
            let load = self.loadImage
            let result = await Task.detached(priority: .userInitiated) { Result { try load(url) } }.value
            guard id == self.openID else { return }
            self.openID = nil
            self.isOpening = false
            // A job started meanwhile (Create, from the other mode) owns the phase and the result.
            let jobRunning = self.isRunning
            switch result {
            case let .success(image):
                self.source = image
                self.sourceName = url.lastPathComponent
                self.maskLayers = []
                self.imageOpened()
                self.updateExtendLayout(keepingChoice: false)
                self.updateUpscaleFactor()
                if !jobRunning {
                    self.editResult = nil
                    self.phase = .idle
                }
            case let .failure(error):
                if !jobRunning { self.phase = .failed(Self.message(for: error as? ImageLoadError ?? .unreadable)) }
            }
        }
    }

    /// Opens a finished image from the history to edit it.
    public func edit(_ item: HistoryItem) {
        open(item.file)
    }

    /// Makes the finished edit the image to edit next, with a fresh mask.
    public func useResultAsSource() {
        guard let editResult else { return }
        open(editResult)
    }

    /// Goes back from the finished edit to the image and mask it was made from (the result stays saved).
    public func discardEditResult() {
        editResult = nil
        if case .done = phase { phase = .idle }
    }

    // MARK: - Job

    /// Makes a new job current: clears the last job's notes, shows `phase` and tells the app (`onJobStart`).
    func beginJob(_ phase: Phase) -> UUID {
        cancelWarmUp()
        let id = UUID()
        jobID = id
        steppedDown = false
        largestSide = nil
        historyNote = nil
        self.phase = phase
        onJobStart?()
        return id
    }

    /// The current job has ended: another can start, and a file that waited opens.
    func endJob() {
        job = nil
        jobID = nil
        openPending()
    }

    func start(_ request: JobRequest, shownPrompt: String) {
        editResult = nil
        self.shownPrompt = shownPrompt
        let (stream, events) = AsyncStream.makeStream(of: JobEvent.self)
        let run = run
        let id = beginJob(.generating(0))
        job = Task {
            // One consumer keeps the events in order; it is drained before the result is applied.
            let consumer = Task { for await event in stream { self.apply(event, of: id) } }
            let result: Result<JobResult, Error>
            do {
                result = .success(try await run(request) { events.yield($0) })
            } catch {
                result = .failure(error)
            }
            events.finish()
            await consumer.value
            await self.finish(result, of: id, task: request.task)
        }
    }

    private func apply(_ event: JobEvent, of id: UUID) {
        guard id == jobID else { return }
        switch event {
        case let .checking(fraction):
            phase = .checking(fraction)
        case let .generating(fraction):
            phase = .generating(fraction)
        case .steppedDown:
            steppedDown = true
        case let .largestSize(side):
            largestSide = side
        case .finished:
            break // the result comes through `run`'s return
        }
    }

    private func finish(_ result: Result<JobResult, Error>, of id: UUID, task: ImageTask) async {
        guard id == jobID else { return }
        switch result {
        case let .success(finished):
            let url = finished.file
            let items = await loadHistory()
            guard id == jobID else { return }
            history = items
            historyNote = finished.historyProblem.map { Self.historyNote($0, savedIn: url) }
            if task != .create { editResult = url }
            phase = .done(url)
        case .failure(JobError.cancelled), .failure(is CancellationError):
            phase = .idle
        case let .failure(error as JobError):
            phase = .failed(Self.message(for: error))
        case .failure:
            phase = .failed(Self.message(for: .engine("")))
        }
        endJob()
    }

    private func openPending() {
        guard let url = pendingOpen else { return }
        pendingOpen = nil
        open(url)
    }
}

public extension StudioState {
    /// Shows a finished image from the history on the canvas (in Create mode).
    public func show(_ item: HistoryItem) {
        guard !isRunning else { return }
        mode = .create
        shownPrompt = item.prompt
        steppedDown = false
        largestSide = nil
        historyNote = nil
        phase = .done(item.file)
    }

    /// Clears a message about the last job or open.
    public func dismissMessage() {
        if case .failed = phase { phase = .idle }
    }
}

public extension StudioState {
    /// Checks the models folder like a job (progress shown, Cancel stops it, no job meanwhile); nothing while a job runs.
    /// Ends idle either way: a model that failed its check shows as not installed, with Download.
    func check(_ work: @escaping Check) {
        guard !isRunning, !isImproving else { return }
        let (stream, events) = AsyncStream.makeStream(of: Double.self)
        let id = beginJob(.checking(0))
        job = Task {
            let consumer = Task { for await fraction in stream { self.apply(.checking(fraction), of: id) } }
            try? await work { events.yield($0) }
            events.finish()
            await consumer.value
            guard id == self.jobID else { return }
            self.phase = .idle
            self.endJob()
        }
    }
}

public extension StudioState {
    /// Takes in which features the installed models allow (after a download or removal, or a tier change).
    func setAvailability(_ availability: [AppFeature: FeatureAvailability]) {
        if availability != self.availability { self.availability = availability }
    }
}

#if DEBUG
extension StudioState {
    /// Debug builds only (`stage`): shows a finished image, alone in the history (nil: none), without a job.
    func stageFinished(_ url: URL?, prompt: String) {
        shownPrompt = prompt
        phase = url.map { .done($0) } ?? .idle
        history = url.map { [HistoryItem(file: $0, date: Date(), task: .create, style: style, prompt: prompt,
                                         variantID: "", seed: 0, width: 0, height: 0)] } ?? []
    }
}
#endif
