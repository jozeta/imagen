import CoreGraphics
import Foundation

/// How Replace and Remove mark the mask. Raw values are stored (`AppSettings.maskTool`): never rename one.
public enum MaskTool: String, CaseIterable, Sendable {
    case brush, select
}

/// What a click does to the mask: becomes it, adds to it (Shift) or takes away from it (Option).
public enum SelectMode: Sendable {
    case replace, add, subtract
}

/// What a mask change was, for the Undo item's title.
public enum MaskChange: Sendable {
    case stroke, selection, clear
}

/// `StudioState`'s nested types, and the initializer the app uses.
public extension StudioState {
    enum Mode: String, CaseIterable, Sendable {
        case create, edit
    }

    enum Phase: Equatable, Sendable {
        case idle
        /// Model files are being hashed before they count (`check`, or a job's `.checking`).
        case checking(Double)
        case generating(Double)
        case failed(String)
        case done(URL)
    }

    /// Runs one job (in the app: `JobRunner.run`). `events` reports progress.
    typealias Run = @Sendable (JobRequest, _ events: @escaping @Sendable (JobEvent) -> Void) async throws -> JobResult

    /// Checks model files (in the app: `ModelCheck.run` on the models folder); reports the fraction done.
    typealias Check = @Sendable (_ progress: @escaping @Sendable (Double) -> Void) async throws -> Void

    /// Runs ✨ Improve prompt (in the app: `JobRunner.improve`): the prompt, the style, the reference images, and
    /// `onText`, told the cleaned text so far (false stops it). Returns the improved prompt.
    typealias Improve = @Sendable (_ prompt: String, _ style: Style, _ references: [CGImage],
                                   _ onText: @escaping @Sendable (String) -> Bool) async throws -> String

    /// Click-to-select (in the app: `JobRunner.select`, or `JobRunner.prepareSelection` for a nil point, which returns
    /// nil): the opened image, its key (one per open), and the click in image pixels. Nil: nothing found there.
    typealias Select = @Sendable (_ image: CGImage, _ key: UUID, _ point: CGPoint?) async throws -> RegionMask?

    /// One reference image: the loaded image and the file it came from.
    struct ReferenceImage: Identifiable, Sendable {
        public let id: UUID
        public let image: CGImage
        public let name: String
        /// Its file claims a provenance stamp (`JobRequest.referencesClaimStamp`).
        public let stamped: Bool

        public init(id: UUID = UUID(), image: CGImage, name: String, stamped: Bool = false) {
            self.id = id
            self.image = image
            self.name = name
            self.stamped = stamped
        }
    }

    /// An improved prompt and the user's text it came from.
    struct Improvement: Equatable, Sendable {
        let original: String
        let improved: String
    }

    /// How many mask changes ⌘Z can undo.
    static let maskUndoLimit = 100

    /// The brush radius range, in image pixels.
    static let brushRadii: ClosedRange<CGFloat> = 5...200

    /// Jobs run on `runner` (tests; the app goes through `AppServices`).
    convenience init(runner: JobRunner, history: HistoryStore) {
        self.init(run: { request, events in
            try await runner.run(request, events: events)
        }, loadHistory: { await history.all() }, improve: { prompt, style, references, onText in
            try await runner.improve(prompt: prompt, style: style, references: references, onText: onText)
        }, referenceURL: { history.referenceURL($0) }, select: { image, key, point in
            guard let point else {
                try await runner.prepareSelection(image: image, key: key)
                return nil
            }
            return try await runner.select(image: image, key: key, at: point)
        })
    }
}
