import Foundation
@testable import ImagenCore

// Token stores and checkers for the account tests. None of them touches the Keychain or the network.

/// Counts whoami checks.
actor CheckCounter {
    private(set) var calls = 0
    func count() { calls += 1 }
}

/// A store whose every operation fails, as a locked or broken Keychain does.
struct FailingTokenStore: TokenStore {
    struct Failure: Error {}
    func read() throws -> HuggingFaceToken? { throw Failure() }
    func save(_ token: HuggingFaceToken) throws { throw Failure() }
    func delete() throws { throw Failure() }
}

/// Counts reads of an in-memory store.
final class CountingTokenStore: TokenStore, @unchecked Sendable {
    let inner = InMemoryTokenStore()
    private let lock = NSLock()
    private var count = 0
    var reads: Int { lock.withLock { count } }
    func read() throws -> HuggingFaceToken? {
        lock.withLock { count += 1 }
        return try inner.read()
    }
    func save(_ token: HuggingFaceToken) throws { try inner.save(token) }
    func delete() throws { try inner.delete() }
}

/// A store whose first read blocks until `finishRead` is signalled; later reads answer at once.
final class SlowReadTokenStore: TokenStore, @unchecked Sendable {
    let inner = InMemoryTokenStore()
    let readStarted = DispatchSemaphore(value: 0)
    let finishRead = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var reads = 0
    func read() throws -> HuggingFaceToken? {
        let token = try inner.read()
        let first = lock.withLock { () -> Bool in
            reads += 1
            return reads == 1
        }
        guard first else { return token }
        readStarted.signal()
        finishRead.wait()
        return token
    }
    func save(_ token: HuggingFaceToken) throws { try inner.save(token) }
    func delete() throws { try inner.delete() }
}

/// A store that reads but refuses to save (as a Keychain that fails to update).
final class ReadOnlyTokenStore: TokenStore, @unchecked Sendable {
    struct Failure: Error {}
    let inner = InMemoryTokenStore()
    func read() throws -> HuggingFaceToken? { try inner.read() }
    func save(_ token: HuggingFaceToken) throws { throw Failure() }
    func delete() throws { try inner.delete() }
}

/// A checker that waits until the test releases it with a result.
actor CheckGate {
    private var waiting: CheckedContinuation<HuggingFaceWhoAmI.Result, Never>?
    private var calledWaiters: [CheckedContinuation<Void, Never>] = []
    private var called = false

    func wait() async -> HuggingFaceWhoAmI.Result {
        called = true
        calledWaiters.forEach { $0.resume() }
        calledWaiters = []
        return await withCheckedContinuation { waiting = $0 }
    }

    func waitUntilCalled() async {
        if called { return }
        await withCheckedContinuation { calledWaiters.append($0) }
    }

    func release(_ result: HuggingFaceWhoAmI.Result) {
        waiting?.resume(returning: result)
        waiting = nil
    }
}

/// The first check waits on the gate; later ones answer at once with the name "second".
actor SlowFirstChecker {
    let gate: CheckGate
    private var calls = 0
    init(gate: CheckGate) { self.gate = gate }
    func check(_ token: HuggingFaceToken) async -> HuggingFaceWhoAmI.Result {
        calls += 1
        if calls == 1 { return await gate.wait() }
        return .accepted(name: "second")
    }
}

/// Records whether each store call ran on the main thread; writes fail on request.
final class ThreadRecordingTokenStore: TokenStore, @unchecked Sendable {
    struct Call: CustomStringConvertible {
        let name: String
        let onMain: Bool
        var description: String { "\(name)\(onMain ? "@main" : "")" }
    }
    struct Failure: Error {}
    private let lock = NSLock()
    private var recorded: [Call] = []
    private let inner = InMemoryTokenStore()
    var failWrites = false
    var calls: [Call] { lock.withLock { recorded } }

    private func record(_ name: String) {
        let call = Call(name: name, onMain: Thread.isMainThread)
        lock.withLock { recorded.append(call) }
    }

    func read() throws -> HuggingFaceToken? {
        record("read")
        return try inner.read()
    }

    func save(_ token: HuggingFaceToken) throws {
        record("save")
        if failWrites { throw Failure() }
        try inner.save(token)
    }

    func delete() throws {
        record("delete")
        if failWrites { throw Failure() }
        try inner.delete()
    }
}

/// An in-memory store whose next read, once `armed`, blocks until `finishRead` is signalled.
final class ArmedReadTokenStore: TokenStore, @unchecked Sendable {
    let inner = InMemoryTokenStore()
    let readStarted = DispatchSemaphore(value: 0)
    let finishRead = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var isArmed = false

    func arm() { lock.withLock { isArmed = true } }

    func read() throws -> HuggingFaceToken? {
        let token = try inner.read()
        let blocks = lock.withLock { () -> Bool in
            defer { isArmed = false }
            return isArmed
        }
        if blocks {
            readStarted.signal()
            finishRead.wait()
        }
        return token
    }

    func save(_ token: HuggingFaceToken) throws { try inner.save(token) }
    func delete() throws { try inner.delete() }
}
