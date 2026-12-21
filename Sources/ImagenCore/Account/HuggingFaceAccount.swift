import Foundation
import Observation

/// The optional Hugging Face account: a token the user pastes in Settings → General, kept in the store (the Keychain)
/// and sent only to `huggingface.co`, for models marked "Needs account". imagen works without one.
///
/// Nothing is read at launch: the state is `.unknown` until `refresh()` reads the store off the main actor (when
/// Settings opens, or a download of a model marked "Needs account" starts), and a stored token then shows as "Signed
/// in" with no request. The token is checked with Hugging Face only when the user presses Save.
///
/// Every Save and Remove starts a new generation: a check or a read that finishes after a newer Save or Remove changes
/// nothing, so a Remove pressed while a Save is checking stays removed. Store calls (the Keychain) never run on the main
/// actor: they run one at a time, in the order they were asked for, on a serial queue; a read that started before a
/// write finished is dropped.
@MainActor @Observable public final class HuggingFaceAccount {
    public enum Status: Equatable, Sendable {
        /// The store hasn't been read yet.
        case unknown
        case signedOut
        /// The account name when Hugging Face gave one at Save (kept in memory only).
        case signedIn(name: String?)
    }

    public typealias Check = @Sendable (HuggingFaceToken) async -> HuggingFaceWhoAmI.Result

    public static let malformedMessage = "This isn't a Hugging Face token. A token starts with hf_ followed by letters "
        + "and digits."
    public static let rejectedMessage = "Hugging Face didn't accept this token."
    public static let unreachableMessage = "Couldn't check the token now."
    public static let keychainMessage = "The token couldn't be saved in or removed from the Keychain. Try again."

    public private(set) var status: Status = .unknown
    /// Save is checking the token with Hugging Face.
    public private(set) var isChecking = false

    @ObservationIgnored private let store: TokenStore
    @ObservationIgnored private let check: Check
    /// Bumped by every Save and Remove; a check or read from an older generation is dropped.
    @ObservationIgnored private var generation = 0
    /// Bumped after every write to the store; a read that started before one is dropped.
    @ObservationIgnored private var writes = 0
    @ObservationIgnored private let queue = DispatchQueue(label: "io.github.jozeta.imagen.token-store", qos: .userInitiated)
    /// Store calls asked for and not finished yet (tests wait on it instead of sleeping).
    @ObservationIgnored private(set) var pendingStoreCalls = 0
    /// Store calls are numbered as they are asked for and hand back their results in that order (`onStore`).
    @ObservationIgnored private var lastTicket = 0
    @ObservationIgnored private var returnedTicket = 0
    @ObservationIgnored private var waitingTurn: [Int: CheckedContinuation<Void, Never>] = [:]

    /// Called after a Remove deleted the token (AppServices stops the downloads that were sending it).
    @ObservationIgnored public var onRemoved: (@MainActor () -> Void)?
    /// Called after a Save wrote a new token.
    @ObservationIgnored public var onSaved: (@MainActor () -> Void)?

    /// Reads the stored token for each download that needs it (never kept in this object). Called off the main actor,
    /// outside the store queue, so it only ever reads (`TokenStore.read()` never writes).
    public nonisolated let tokenProvider: @Sendable () -> String?

    public init(store: TokenStore, check: @escaping Check = { await HuggingFaceWhoAmI.check($0) }) {
        self.store = store
        self.check = check
        tokenProvider = { (try? store.read())?.value }
    }

    public var isSignedIn: Bool {
        if case .signedIn = status { return true }
        return false
    }

    /// The store was read and holds no token (or can't be read, so no token would be sent).
    public var isSignedOut: Bool { status == .signedOut }

    /// "Not signed in. …", "Signed in as <name>" or "Signed in".
    public var statusText: String {
        switch status {
        case .unknown: return "Looking for a saved token…"
        case .signedOut: return "Not signed in. Only needed for models marked 'Needs account'."
        case let .signedIn(name?): return "Signed in as \(name)"
        case .signedIn(nil): return "Signed in"
        }
    }

    /// Reads the store off the main actor and shows what it holds (no request). An account name from Save stays.
    public func refresh() async {
        let started = (generation, writes)
        let stored = await isStored()
        guard started == (generation, writes) else { return }
        if !stored {
            status = .signedOut
        } else if !isSignedIn {
            status = .signedIn(name: nil)
        }
    }

    /// Validates the text, checks it with Hugging Face and saves it. Returns the message to show, nil when it worked
    /// (or when a newer Save or Remove came first). A malformed or rejected token is not saved; one that couldn't be
    /// checked (no connection) is.
    public func save(_ text: String) async -> String? {
        guard let token = try? HuggingFaceToken(validating: text) else { return Self.malformedMessage }
        generation += 1
        let mine = generation
        isChecking = true
        let result = await check(token)
        guard mine == generation else { return nil }
        isChecking = false
        switch result {
        case .rejected:
            return Self.rejectedMessage
        case let .accepted(name):
            return await keep(token, as: .signedIn(name: name), generation: mine) ? nil : Self.keychainMessage
        case .unreachable:
            return await keep(token, as: .signedIn(name: nil), generation: mine) ? Self.unreachableMessage
                : Self.keychainMessage
        }
    }

    /// Deletes the stored token, and drops a check still running. Returns the message to show, nil when it worked.
    public func remove() async -> String? {
        generation += 1
        let mine = generation
        isChecking = false
        let store = store
        let removed = await onStore { () -> Bool in
            try? store.migrateIfNeeded()
            return (try? store.delete()) != nil
        }
        writes += 1
        if removed {
            if mine == generation { status = .signedOut }
            onRemoved?()
            return nil
        }
        await settleFromStore(generation: mine)
        return Self.keychainMessage
    }

    /// Writes the token; on success shows `signedIn` unless a newer Save or Remove came meanwhile.
    private func keep(_ token: HuggingFaceToken, as signedIn: Status, generation mine: Int) async -> Bool {
        let store = store
        let saved = await onStore { () -> Bool in
            try? store.migrateIfNeeded()
            return (try? store.save(token)) != nil
        }
        writes += 1
        if saved {
            if mine == generation { status = signedIn }
            onSaved?()
            return true
        }
        await settleFromStore(generation: mine)
        return false
    }

    /// After a failed write: shows what the store really holds.
    private func settleFromStore(generation mine: Int) async {
        let store = store
        let stored = await onStore { () -> Bool in
            try? store.migrateIfNeeded()
            return (try? store.read()) != nil
        }
        guard mine == generation else { return }
        status = stored ? .signedIn(name: nil) : .signedOut
    }

    /// Whether the store holds a token (an unreadable store counts as none: no token would be sent).
    private func isStored() async -> Bool {
        let store = store
        return await onStore { (try? store.read()) != nil }
    }

    /// Runs a store call on the serial queue, off the main actor, after every call asked for before it, and returns
    /// after every earlier call has returned. The queue runs them in order, but the main actor may resume their callers
    /// in another order: without the turn, a read queued behind a Save's write could report before the Save had marked
    /// its write (`writes`, `onSaved`), and a download would take the token change as one made after it started.
    private func onStore<T: Sendable>(_ call: @escaping @Sendable () -> T) async -> T {
        lastTicket += 1
        let ticket = lastTicket
        pendingStoreCalls += 1
        defer { pendingStoreCalls -= 1 }
        let result = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: call()) }
        }
        if returnedTicket != ticket - 1 {
            await withCheckedContinuation { waitingTurn[ticket] = $0 }
        }
        returnedTicket = ticket
        waitingTurn.removeValue(forKey: ticket + 1)?.resume()
        return result
    }
}
