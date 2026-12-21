import Foundation
import XCTest
@testable import ImagenCore

extension XCTestCase {
    /// Polls the main actor until `condition` holds (events reach the state asynchronously).
    @MainActor
    func waitFor(_ condition: @MainActor () -> Bool, timeout: Duration = .seconds(2),
                 file: StaticString = #filePath, line: UInt = #line) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            guard clock.now < deadline else {
                XCTFail("timed out waiting", file: file, line: line)
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Jobs the test drives by hand: each records its request, then waits for `succeed` or `fail` (or a cancel). Several can
/// be in flight (a cancelled job that hasn't returned yet and a newer one); the methods act on the newest unless given
/// a job number (0 is the first job started).
@MainActor
final class FakeJob {
    private final class Call {
        let request: JobRequest
        let events: @Sendable (JobEvent) -> Void
        let confirm: @Sendable (ModelVariant) async -> Bool
        var finish: CheckedContinuation<JobResult, Error>?
        var cancelled = false

        init(request: JobRequest, events: @escaping @Sendable (JobEvent) -> Void,
             confirm: @escaping @Sendable (ModelVariant) async -> Bool) {
            self.request = request
            self.events = events
            self.confirm = confirm
        }
    }

    private var calls: [Call] = []

    var requests: [JobRequest] { calls.map(\.request) }
    /// The newest job is waiting for its result.
    var started: Bool { calls.last?.finish != nil }
    /// How many jobs have started, finished or not.
    var count: Int { calls.count }
    var wasCancelled: Bool { calls.last?.cancelled ?? false }

    nonisolated var runner: StudioState.Run {
        { request, events, confirm in try await self.run(request, events: events, confirm: confirm) }
    }

    private func run(_ request: JobRequest, events: @escaping @Sendable (JobEvent) -> Void,
                     confirm: @escaping @Sendable (ModelVariant) async -> Bool) async throws -> JobResult {
        let call = Call(request: request, events: events, confirm: confirm)
        calls.append(call)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { call.finish = $0 }
        } onCancel: {
            Task { @MainActor in call.cancelled = true }
        }
    }

    private func call(_ job: Int?) -> Call? {
        job.map { calls.indices.contains($0) ? calls[$0] : nil } ?? calls.last
    }

    func emit(_ event: JobEvent, job: Int? = nil) {
        call(job)?.events(event)
    }

    func ask(_ variant: ModelVariant, job: Int? = nil) async -> Bool {
        guard let confirm = call(job)?.confirm else { return false }
        return await confirm(variant)
    }

    func succeed(_ url: URL, historyProblem: HistoryProblem? = nil, job: Int? = nil) {
        let call = call(job)
        call?.finish?.resume(returning: JobResult(file: url, historyProblem: historyProblem))
        call?.finish = nil
    }

    func fail(_ error: Error, job: Int? = nil) {
        let call = call(job)
        call?.finish?.resume(throwing: error)
        call?.finish = nil
    }
}
