import Foundation
import os

/// Connects `JobRunner`'s one download question (fixed when the runner is made) to whichever job is running, so
/// each job can ask its own user interface. With no job registered the answer is "no".
public final class ConsentRelay: Sendable {
    public typealias Confirm = @Sendable (ModelVariant) async -> Bool

    public struct Token: Equatable, Sendable {
        fileprivate let id: UUID
    }

    private struct Entry: Sendable {
        var token: Token
        var confirm: Confirm
    }

    private let current = OSAllocatedUnfairLock<Entry?>(initialState: nil)

    public init() {}

    /// Pass this as `JobRunner`'s `confirmDownload`.
    public func ask(_ variant: ModelVariant) async -> Bool {
        guard let confirm = current.withLock({ $0?.confirm }) else { return false }
        return await confirm(variant)
    }

    /// Makes `confirm` the one asked from now on.
    public func begin(_ confirm: @escaping Confirm) -> Token {
        let token = Token(id: UUID())
        current.withLock { $0 = Entry(token: token, confirm: confirm) }
        return token
    }

    /// Stops asking `token`'s handler; a newer job's handler stays.
    public func end(_ token: Token) {
        current.withLock { if $0?.token == token { $0 = nil } }
    }

    /// Runs `body` with `confirm` as the handler.
    public func during<T>(asking confirm: @escaping Confirm, _ body: () async throws -> T) async rethrows -> T {
        let token = begin(confirm)
        defer { end(token) }
        return try await body()
    }
}
