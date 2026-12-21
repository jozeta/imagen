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
/// nothing, so a Remove pressed while a Save is checking stays removed.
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

    /// Reads the stored token for each download that needs it (never kept in this object). Called off the main actor.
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
        let started = generation
        let store = store
        let stored = await Task.detached(priority: .userInitiated) { (try? store.read()) != nil }.value
        guard started == generation else { return }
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
            return keep(token, as: .signedIn(name: name)) ? nil : Self.keychainMessage
        case .unreachable:
            return keep(token, as: .signedIn(name: nil)) ? Self.unreachableMessage : Self.keychainMessage
        }
    }

    /// Deletes the stored token, and drops a check still running. Returns the message to show, nil when it worked.
    public func remove() -> String? {
        generation += 1
        isChecking = false
        do {
            try store.delete()
            status = .signedOut
            return nil
        } catch {
            settleFromStore()
            return Self.keychainMessage
        }
    }

    private func keep(_ token: HuggingFaceToken, as signedIn: Status) -> Bool {
        do {
            try store.save(token)
            status = signedIn
            return true
        } catch {
            settleFromStore()
            return false
        }
    }

    /// After a failed write: shows what the store really holds (a user action, so reading here is fine).
    private func settleFromStore() {
        status = (try? store.read()) == nil ? .signedOut : .signedIn(name: nil)
    }
}
