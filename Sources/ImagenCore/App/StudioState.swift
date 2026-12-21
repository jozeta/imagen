import Foundation
import Observation

/// What the window shows and does: the user's choices, the running job's phase, the download question and the
/// history. The views only read this and call its methods; jobs run off the main actor through `run`.
@MainActor @Observable public final class StudioState {
    public enum Mode: String, CaseIterable, Sendable {
        case create, edit
    }

    public enum Phase: Equatable, Sendable {
        case idle
        case downloading(Double)
        case generating(Double)
        case failed(String)
        case done(URL)
    }

    /// Runs one job (in the app: `JobRunner.run`). `events` reports progress; `confirm` asks the user before a
    /// download and answers false if the job is cancelled while asking.
    public typealias Run = @Sendable (JobRequest, _ events: @escaping @Sendable (JobEvent) -> Void,
                                      _ confirm: @escaping @Sendable (ModelVariant) async -> Bool) async throws -> URL

    public var mode: Mode = .create
    public var profile: Profile = .photo
    public var aspect: AspectRatio = .square
    public var prompt = ""
    public private(set) var phase: Phase = .idle
    /// Newest first.
    public private(set) var history: [HistoryItem] = []
    /// The model the running job wants to download; the consent sheet shows while this is set.
    public private(set) var pendingConsent: ModelVariant?
    /// The memory guard made the running (or last) job smaller than this Mac's usual size.
    public private(set) var steppedDown = false
    /// The description of the image on the canvas (for its accessibility label).
    public private(set) var shownPrompt = ""

    private let run: Run
    private let loadHistory: @Sendable () async -> [HistoryItem]
    private var job: Task<Void, Never>?
    /// Identifies the current job, so a cancelled job's late events and result are ignored.
    private var jobID: UUID?
    private var consent: CheckedContinuation<Bool, Never>?

    public init(run: @escaping Run, loadHistory: @escaping @Sendable () async -> [HistoryItem] = { [] }) {
        self.run = run
        self.loadHistory = loadHistory
    }

    public var isRunning: Bool { jobID != nil }

    public var canGenerate: Bool {
        mode == .create && !isRunning && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func refreshHistory() async {
        history = await loadHistory()
    }

    /// Starts a Create job with the current profile, size and description; does nothing if `canGenerate` is false.
    public func generate() {
        guard canGenerate else { return }
        let id = UUID()
        let request = JobRequest(task: .create, profile: profile, prompt: prompt, aspect: aspect)
        jobID = id
        steppedDown = false
        shownPrompt = prompt
        phase = .generating(0)

        let (stream, events) = AsyncStream.makeStream(of: JobEvent.self)
        let run = run
        job = Task {
            // One consumer keeps the events in order; it is drained before the result is applied.
            let consumer = Task { for await event in stream { self.apply(event, of: id) } }
            let result: Result<URL, Error>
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
            await self.finish(result, of: id)
        }
    }

    /// Stops the running job and goes back to idle at once; an open download question is answered "no".
    public func cancel() {
        guard isRunning else { return }
        job?.cancel()
        job = nil
        jobID = nil
        resolveConsent(false)
        phase = .idle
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
        phase = .done(item.file)
    }

    // MARK: - Job

    private func apply(_ event: JobEvent, of id: UUID) {
        guard id == jobID else { return }
        switch event {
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

    private func finish(_ result: Result<URL, Error>, of id: UUID) async {
        guard id == jobID else { return }
        switch result {
        case let .success(url):
            let items = await loadHistory()
            guard id == jobID else { return }
            history = items
            phase = .done(url)
        case .failure(JobError.cancelled), .failure(JobError.downloadDeclined), .failure(is CancellationError):
            phase = .idle
        case let .failure(error as JobError):
            phase = .failed(Self.message(for: error))
        case .failure:
            phase = .failed(Self.message(for: .engine("")))
        }
        job = nil
        jobID = nil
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

    // MARK: - Text

    private static let gib: Double = 1_073_741_824
    private static let gigabyte: Double = 1_000_000_000

    /// The user-facing text for a failed job. Never includes the raw error. (One flat, exhaustive case per error reads
    /// best here, so the case count is the complexity.)
    public static func message(for error: JobError) -> String { // swiftlint:disable:this cyclomatic_complexity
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
    public static func gigabytes(_ bytes: Int64, unit: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double(bytes) / unit)
    }

    /// The accessibility value of a progress bar: "40 percent".
    public static func percentText(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded())) percent"
    }
}

public extension StudioState {
    /// The app's wiring: jobs run on `runner` (made with `relay.ask` as its `confirmDownload`), and each job's
    /// download question reaches this state through `relay`.
    convenience init(runner: JobRunner, relay: ConsentRelay, history: HistoryStore) {
        self.init(run: { request, events, confirm in
            try await relay.during(asking: confirm) { try await runner.run(request, events: events) }
        }, loadHistory: { await history.all() })
    }
}
