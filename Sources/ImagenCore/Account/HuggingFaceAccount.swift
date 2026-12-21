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

    /// Called after a Remove deleted the token (AppServices stops the downloads that were sending it).
    @ObservationIgnored public var onRemoved: (@MainActor () -> Void)?
    /// Called after a Save wrote a new token.
    @ObservationIgnored public var onSaved: (@MainActor () -> Void)?
    /// Counts the writes that changed what is stored, so a download can tell whether the token it sent is still the
    /// stored one. Its lock is never held across a Keychain call.
    @ObservationIgnored private nonisolated let ledger: TokenLedger

    /// Reads the stored token for each download that needs it (never kept in this object). Called off the main actor,
    /// outside the store queue, so it only ever reads (`TokenStore.read()` never writes).
    public nonisolated let tokenProvider: @Sendable () -> String?

    public init(store: TokenStore, check: @escaping Check = { await HuggingFaceWhoAmI.check($0) }) {
        self.store = store
        self.check = check
        let ledger = TokenLedger()
        self.ledger = ledger
        tokenProvider = { (try? store.read())?.value }
    }

    public var isSignedIn: Bool {
        if case .signedIn = status { return true }
        return false
    }

    /// The store was read and holds no token (or can't be read, so no token would be sent).
    public var isSignedOut: Bool { status == .signedOut }

    /// The stored token (nil when none can be read) and the number of token writes it belongs to. Off the main actor;
    /// only reads.
    public nonisolated func readToken() -> TokenRead {
        let store = store
        return ledger.readWithCount { (try? store.read())?.value }
    }

    /// The number of writes that changed what is stored (successful Saves, and Removes that took a token away). Never
    /// waits for a Keychain call.
    public nonisolated var tokenWrites: Int { ledger.count }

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
        let (store, ledger) = (store, ledger)
        let removed = await onStore { () -> Bool in
            try? store.migrateIfNeeded()
            let held = (try? store.read()) != nil
            guard (try? store.delete()) != nil else { return false }
            if held { ledger.recordWrite() } // only a removal that took a token away changes what is stored
            return true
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
        let (store, ledger) = (store, ledger)
        let saved = await onStore { () -> Bool in
            try? store.migrateIfNeeded()
            guard (try? store.save(token)) != nil else { return false }
            ledger.recordWrite()
            return true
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

    /// Runs a store call on the serial queue, off the main actor, after every call asked for before it.
    private func onStore<T: Sendable>(_ call: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: call()) }
        }
    }
}

/// A token read and the write count at that moment. Its descriptions never show the token.
public struct TokenRead: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let token: String?
    public let writes: Int

    public var description: String { "TokenRead(token: \(token == nil ? "none" : "redacted"), writes: \(writes))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["writes": writes], displayStyle: .struct) }
}

/// Counts token writes. The lock only ever guards the count: Keychain calls happen outside it, so reading the count
/// never waits for one (a Keychain prompt included).
final class TokenLedger: @unchecked Sendable {
    private let lock = NSLock()
    private var writes = 0

    var count: Int { lock.withLock { writes } }

    /// After a write that changed what is stored.
    func recordWrite() {
        lock.withLock { writes += 1 }
    }

    /// Reads the token between two looks at the count; when a write came in between, reads once more and gives the
    /// latest pair.
    func readWithCount(_ load: () -> String?) -> TokenRead {
        var before = count
        var token = load()
        var after = count
        if after != before {
            before = after
            token = load()
            after = count
        }
        return TokenRead(token: token, writes: after)
    }
}
