import CoreGraphics
import Foundation
import Observation

/// What the window shows and does: the user's choices, the image being edited and its mask, the running job's phase,
/// the download question and the history. The views only read this and call its methods; jobs run off the main actor
/// through `run`, and images open off it too. Its types and the app's initializer are in `StudioState+Types`.
@MainActor @Observable public final class StudioState {
    public var mode: Mode = .create
    /// The chosen profile; it shows its own last chosen style.
    public var profile: Profile = .photo {
        didSet { if profile != oldValue { onChoiceChange?(style) } }
    }
    /// Each profile's last chosen style; a profile not in here has its default.
    public internal(set) var chosenStyles: [Profile: Style] = [:]
    /// Told the new style (and so its profile) whenever the profile or style changes (the app saves it).
    @ObservationIgnored public var onChoiceChange: ((Style) -> Void)?
    /// Called synchronously when a job's task is created, before it runs a line (the app counts the job as live).
    @ObservationIgnored public var onJobStart: (() -> Void)?
    public var aspect: AspectRatio = .square
    /// Create's description.
    public var prompt = ""
    public private(set) var phase: Phase = .idle
    /// Newest first.
    public private(set) var history: [HistoryItem] = []
    /// The model the running job wants to download; the consent sheet shows while this is set.
    public private(set) var pendingConsent: ModelVariant?
    /// The memory guard made the running (or last) job smaller than this Mac's usual size.
    public private(set) var steppedDown = false
    /// The last job's image was saved but isn't in the history: where it is, and why (see `historyNote(_:savedIn:)`).
    public private(set) var historyNote: String?
    /// The description of the image on the canvas (for its accessibility label).
    public private(set) var shownPrompt = ""

    // MARK: Edit

    /// Replace, Remove or Instruct (Create is not an edit).
    public var editTask: ImageTask = .replace
    /// What goes in the mask (Replace) or the instruction (Instruct).
    public var editPrompt = ""
    /// What Remove takes away (optional).
    public var removeTarget = ""
    /// The image being edited, full size.
    public private(set) var source: CGImage?
    /// The opened file's name (for the canvas's accessibility label).
    public private(set) var sourceName = ""
    public private(set) var isOpening = false
    /// The mask, in image pixels, in the order painted.
    public private(set) var strokes: [BrushStroke] = []
    public var erasing = false
    /// In image pixels, held within `brushRadii`.
    public var brushRadius: CGFloat {
        get { radius }
        set { radius = min(max(newValue, Self.brushRadii.lowerBound), Self.brushRadii.upperBound) }
    }
    /// A finished edit, shown until the user keeps it (`useResultAsSource`) or goes back (`discardEditResult`).
    public private(set) var editResult: URL?

    private var radius: CGFloat = 40
    private let run: Run
    private let loadHistory: @Sendable () async -> [HistoryItem]
    private let loadImage: @Sendable (URL) throws -> CGImage
    private var job: Task<Void, Never>?
    /// Identifies the current job, so a cancelled job's late events and result are ignored.
    private var jobID: UUID?
    private var consent: CheckedContinuation<Bool, Never>?
    /// Identifies the latest open, so an older, slower open can't replace a newer image.
    private var openID: UUID?
    /// A file asked to open while a job ran (from Finder or the command line); the newest opens when the job ends.
    private var pendingOpen: URL?

    /// `loadImage` opens a file to edit (tests can slow it down).
    public init(run: @escaping Run, loadHistory: @escaping @Sendable () async -> [HistoryItem] = { [] },
                loadImage: @escaping @Sendable (URL) throws -> CGImage = { try ImageLoader.load($0) }) {
        self.run = run
        self.loadHistory = loadHistory
        self.loadImage = loadImage
    }

    public var isRunning: Bool { jobID != nil }

    public var canGenerate: Bool {
        mode == .create && !isRunning && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The edit button is enabled: an image is open and, except for Remove, there is text. A missing mask is reported
    /// by `edit()` instead, so the user learns what to do.
    public var canEdit: Bool {
        mode == .edit && !isRunning && !isOpening && source != nil
            && (editTask == .remove || !editPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    public func refreshHistory() async {
        history = await loadHistory()
    }

    /// Starts a Create job with the current style, size and description; does nothing if `canGenerate` is false.
    public func generate() {
        guard canGenerate else { return }
        start(JobRequest(task: .create, style: style, prompt: prompt, aspect: aspect), shownPrompt: prompt)
    }

    /// Starts the chosen edit on the open image; does nothing if `canEdit` is false. Replace and Remove without a painted
    /// mask show the mask message instead of running.
    public func edit() {
        guard canEdit, let source else { return }
        let task = editTask == .create ? .replace : editTask
        if task != .instruct, !strokes.contains(where: { !$0.erases }) {
            phase = .failed(Self.message(for: .mask(.empty)))
            return
        }
        let target = task == .remove ? ProfilePreset.removeInstructionTarget(removeTarget) : nil
        let request = JobRequest(task: task, style: style, prompt: task == .remove ? "" : editPrompt, source: source,
                                 strokes: task == .instruct ? [] : strokes, removeTarget: target)
        start(request, shownPrompt: task == .remove ? target.map { "Removed the \($0)" } ?? "Removed part of the image"
            : editPrompt)
    }

    /// Stops the running job and goes back to idle at once; an open download question is answered "no".
    public func cancel() {
        guard isRunning else { return }
        job?.cancel()
        resolveConsent(false)
        steppedDown = false
        phase = .idle
        endJob()
    }

    /// The answer from the download sheet; only the first answer to a question counts.
    public func answerConsent(_ answer: Bool) {
        resolveConsent(answer)
    }

    /// Shows a finished image from the history on the canvas (in Create mode).
    public func show(_ item: HistoryItem) {
        guard !isRunning else { return }
        mode = .create
        shownPrompt = item.prompt
        steppedDown = false
        historyNote = nil
        phase = .done(item.file)
    }

    /// Clears a message about the last job or open.
    public func dismissMessage() {
        if case .failed = phase { phase = .idle }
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
                self.strokes = []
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

    // MARK: - Brush

    public func addStroke(_ stroke: BrushStroke) {
        guard !stroke.points.isEmpty else { return }
        strokes.append(stroke)
        dismissMessage()
    }

    /// `[` and `]`: about a tenth of the current size (at least 5 pixels), held within `brushRadii`.
    public func adjustBrush(larger: Bool) {
        let step = max(5, (brushRadius / 10).rounded())
        brushRadius += larger ? step : -step
    }

    public func undoStroke() {
        _ = strokes.popLast()
    }

    public func clearMask() {
        strokes = []
    }

    // MARK: - Job

    /// Makes a new job current: clears the last job's notes, shows `phase` and tells the app (`onJobStart`).
    private func beginJob(_ phase: Phase) -> UUID {
        let id = UUID()
        jobID = id
        steppedDown = false
        historyNote = nil
        self.phase = phase
        onJobStart?()
        return id
    }

    /// The current job has ended: another can start, and a file that waited opens.
    private func endJob() {
        job = nil
        jobID = nil
        openPending()
    }

    private func start(_ request: JobRequest, shownPrompt: String) {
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
                result = .success(try await run(request, { events.yield($0) }, { variant in
                    if Task.isCancelled { return false }
                    return await self.askConsent(variant, for: id)
                }))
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
        case let .downloading(fraction):
            phase = .downloading(fraction)
        case let .generating(fraction):
            phase = .generating(fraction)
        case .steppedDown:
            steppedDown = true
        case .needsDownload, .finished:
            break // the question comes through `confirm`; the result through `run`'s return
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
        case .failure(JobError.cancelled), .failure(JobError.downloadDeclined), .failure(is CancellationError):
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

    private func askConsent(_ variant: ModelVariant, for id: UUID) async -> Bool {
        guard id == jobID else { return false }
        resolveConsent(false) // never leave an earlier question hanging
        return await withCheckedContinuation { continuation in
            consent = continuation
            pendingConsent = variant
        }
    }

    private func resolveConsent(_ answer: Bool) {
        pendingConsent = nil
        guard let continuation = consent else { return }
        consent = nil
        continuation.resume(returning: answer)
    }
}

public extension StudioState {
    /// Checks the models folder like a job (progress shown, Cancel stops it, no job meanwhile); nothing while a job runs.
    /// Ends idle either way: a component that failed is offered for download by the next job that needs it.
    func check(_ work: @escaping Check) {
        guard !isRunning else { return }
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

#if DEBUG
public extension StudioState {
    /// Debug builds only (`ScreenshotScene`): shows `scene` without starting a job or a download. The consent sheet
    /// shown this way has no job behind it; either answer just closes it. The history shows only the scene's own
    /// finished image, never the user's.
    func stage(_ scene: ScreenshotScene, consentVariant: ModelVariant?) async throws {
        history = []
        switch scene {
        case let .editMask(url, prompt):
            let load = loadImage
            let image = try await Task.detached(priority: .userInitiated) { try load(url) }.value
            mode = .edit
            editTask = .replace
            editPrompt = prompt
            source = image
            sourceName = url.lastPathComponent
            strokes = Self.screenshotStrokes(width: CGFloat(image.width), height: CGFloat(image.height))
            brushRadius = strokes.first?.radius ?? brushRadius
        case let .consent(prompt):
            mode = .create
            self.prompt = prompt
            pendingConsent = consentVariant
        case let .done(url, prompt):
            mode = .create
            self.prompt = prompt
            shownPrompt = prompt
            phase = .done(url)
            history = [HistoryItem(file: url, date: Date(), task: .create, style: style, prompt: prompt,
                                   variantID: "", seed: 0, width: 0, height: 0)]
        case let .styles(url, prompt):
            mode = .create
            // Not reported: a screenshot doesn't change the user's saved choice.
            restoreChoices(profile: .artCartoon, styles: chosenStyles.merging([.artCartoon: .darkAntihero]) { $1 })
            self.prompt = prompt
            shownPrompt = prompt
            phase = url.map { .done($0) } ?? .idle
            history = url.map { [HistoryItem(file: $0, date: Date(), task: .create, style: style, prompt: prompt,
                                             variantID: "", seed: 0, width: 0, height: 0)] } ?? []
        }
    }

    /// Five horizontal strokes over the lower middle of the image.
    private static func screenshotStrokes(width: CGFloat, height: CGFloat) -> [BrushStroke] {
        let radius = min(max(height * 0.045, brushRadii.lowerBound), brushRadii.upperBound)
        return [0.50, 0.57, 0.64, 0.71, 0.78].map { row in
            BrushStroke(points: stride(from: 0.15, through: 0.89, by: 0.02).map { CGPoint(x: width * $0, y: height * row) },
                        radius: radius, erases: false)
        }
    }
}
#endif
