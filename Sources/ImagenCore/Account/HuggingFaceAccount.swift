import Foundation
import Observation

/// The optional Hugging Face account: a token the user pastes in Settings → General, kept in the store (the Keychain)
/// and sent only to `huggingface.co`, for models marked "Needs account". imagen works without one.
///
/// At launch the state comes from the store alone, with no request: a stored token shows as "Signed in". The token is
/// checked with Hugging Face only when the user presses Save.
@MainActor @Observable public final class HuggingFaceAccount {
    public enum Status: Equatable, Sendable {
        case signedOut
        /// The account name when Hugging Face gave one at Save (kept in memory only).
        case signedIn(name: String?)
    }

    public typealias Check = @Sendable (HuggingFaceToken) async -> HuggingFaceWhoAmI.Result

    public static let malformedMessage = "This isn't a Hugging Face token. A token starts with hf_ followed by letters and "
        + "digits."
    public static let rejectedMessage = "Hugging Face didn't accept this token."
    public static let unreachableMessage = "Couldn't check the token now."
    public static let keychainMessage = "The token couldn't be saved in or removed from the Keychain. Try again."

    public private(set) var status: Status
    /// Save is checking the token with Hugging Face.
    public private(set) var isChecking = false

    @ObservationIgnored private let store: TokenStore
    @ObservationIgnored private let check: Check

    /// Reads the stored token for each download that needs it (never kept in this object).
    public nonisolated let tokenProvider: @Sendable () -> String?

    public init(store: TokenStore, check: @escaping Check = { await HuggingFaceWhoAmI.check($0) }) {
        self.store = store
        self.check = check
        tokenProvider = { (try? store.read())?.value }
        status = (try? store.read()) == nil ? .signedOut : .signedIn(name: nil)
    }

    public var isSignedIn: Bool { status != .signedOut }

    /// "Not signed in. …", "Signed in as <name>" or "Signed in".
    public var statusText: String {
        switch status {
        case .signedOut: return "Not signed in. Only needed for models marked 'Needs account'."
        case let .signedIn(name?): return "Signed in as \(name)"
        case .signedIn(nil): return "Signed in"
        }
    }

    /// Validates the text, checks it with Hugging Face and saves it. Returns the message to show, nil when it worked.
    /// A malformed or rejected token is not saved; one that couldn't be checked (no connection) is.
    public func save(_ text: String) async -> String? {
        guard let token = try? HuggingFaceToken(validating: text) else { return Self.malformedMessage }
        isChecking = true
        let result = await check(token)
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

    /// Deletes the stored token. Returns the message to show, nil when it worked.
    public func remove() -> String? {
        do {
            try store.delete()
            status = .signedOut
            return nil
        } catch {
            return Self.keychainMessage
        }
    }

    private func keep(_ token: HuggingFaceToken, as signedIn: Status) -> Bool {
        do {
            try store.save(token)
            status = signedIn
            return true
        } catch {
            return false
        }
    }
}
