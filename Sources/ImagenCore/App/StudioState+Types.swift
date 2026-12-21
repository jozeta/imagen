import CoreGraphics
import Foundation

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

    /// The brush radius range, in image pixels.
    static let brushRadii: ClosedRange<CGFloat> = 5...200

    /// Jobs run on `runner` (tests; the app goes through `AppServices`).
    convenience init(runner: JobRunner, history: HistoryStore) {
        self.init(run: { request, events in
            try await runner.run(request, events: events)
        }, loadHistory: { await history.all() })
    }
}
