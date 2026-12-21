import Foundation
import Security

/// Where the Hugging Face token is kept. The app's store is the Keychain; tests use `InMemoryTokenStore`.
public protocol TokenStore: Sendable {
    /// The stored token; nil when there is none (or what is stored isn't a valid token).
    func read() throws -> HuggingFaceToken?
    /// Saves the token, replacing any stored one.
    func save(_ token: HuggingFaceToken) throws
    /// Removes the stored token; nothing happens when there is none.
    func delete() throws
}

/// Keeps the token in memory only (tests, and screenshot runs that must not touch the owner's Keychain).
public final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: HuggingFaceToken?

    public init() {}

    public func read() throws -> HuggingFaceToken? {
        lock.lock()
        defer { lock.unlock() }
        return token
    }

    public func save(_ token: HuggingFaceToken) throws {
        lock.lock()
        defer { lock.unlock() }
        self.token = token
    }

    public func delete() throws {
        lock.lock()
        defer { lock.unlock() }
        token = nil
    }
}

public struct KeychainError: Error, Equatable, Sendable {
    public let status: OSStatus
}

/// The Keychain calls the store makes (tests give a fake one; unit tests never touch the real Keychain).
public struct KeychainAPI: Sendable {
    public var copy: @Sendable ([String: Any]) -> (OSStatus, Data?)
    public var add: @Sendable ([String: Any]) -> OSStatus
    public var update: @Sendable ([String: Any], [String: Any]) -> OSStatus
    public var delete: @Sendable ([String: Any]) -> OSStatus

    public init(copy: @escaping @Sendable ([String: Any]) -> (OSStatus, Data?),
                add: @escaping @Sendable ([String: Any]) -> OSStatus,
                update: @escaping @Sendable ([String: Any], [String: Any]) -> OSStatus,
                delete: @escaping @Sendable ([String: Any]) -> OSStatus) {
        self.copy = copy
        self.add = add
        self.update = update
        self.delete = delete
    }

    /// The real Keychain.
    public static let system = KeychainAPI(copy: { query in
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result as? Data)
    }, add: { SecItemAdd($0 as CFDictionary, nil) },
    update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
    delete: { SecItemDelete($0 as CFDictionary) })
}

/// The token as one generic password (service `io.github.jozeta.imagen.huggingface`, account `token`), never
/// synchronized through iCloud.
///
/// It is kept in the data protection keychain, where `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` applies (usable
/// only while the Mac is unlocked, never restored to another Mac), when the app's signature carries an application
/// identifier. A build without one (`swift run`, an ad hoc or Developer ID build without a provisioning profile) gets
/// `errSecMissingEntitlement` there; only then does the store fall back to the login keychain, where the accessibility
/// attribute is ignored and macOS may ask for the keychain password when a rebuilt app reads an item an earlier build
/// made.
public struct KeychainTokenStore: TokenStore {
    static let service = "io.github.jozeta.imagen.huggingface"
    static let account = "token"

    private let api: KeychainAPI

    public init(api: KeychainAPI = .system) {
        self.api = api
    }

    /// What finds the item, in the data protection keychain or in the login keychain.
    static func itemQuery(dataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecAttrSynchronizable as String: false]
        if dataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    /// Runs a call in the data protection keychain, and again in the login keychain only when this build lacks the
    /// entitlement for the first.
    private func run<T>(_ call: (_ dataProtection: Bool) -> (OSStatus, T)) -> (OSStatus, T) {
        let first = call(true)
        return first.0 == errSecMissingEntitlement ? call(false) : first
    }

    public func read() throws -> HuggingFaceToken? {
        let (status, data) = run { dataProtection -> (OSStatus, Data?) in
            var query = Self.itemQuery(dataProtection: dataProtection)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            return api.copy(query)
        }
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data, let text = String(data: data, encoding: .utf8) else { return nil }
        return try? HuggingFaceToken(validating: text)
    }

    /// Updates the item in place, or adds it when there is none: a failure never loses the token already stored.
    public func save(_ token: HuggingFaceToken) throws {
        let data = Data(token.value.utf8)
        var (status, _) = run { dataProtection in
            (api.update(Self.itemQuery(dataProtection: dataProtection), [kSecValueData as String: data]), ())
        }
        if status == errSecItemNotFound {
            (status, _) = run { dataProtection in
                var query = Self.itemQuery(dataProtection: dataProtection)
                query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                query[kSecAttrLabel as String] = "imagen Hugging Face token"
                query[kSecValueData as String] = data
                return (api.add(query), ())
            }
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func delete() throws {
        let (status, _) = run { dataProtection in (api.delete(Self.itemQuery(dataProtection: dataProtection)), ()) }
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
