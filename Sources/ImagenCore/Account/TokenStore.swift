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

/// The token in the login Keychain: one generic password (service `io.github.jozeta.imagen.huggingface`, account
/// `token`), usable only while the Mac is unlocked, on this Mac only, never synchronized through iCloud.
public struct KeychainTokenStore: TokenStore {
    static let service = "io.github.jozeta.imagen.huggingface"
    static let account = "token"

    public init() {}

    /// What finds the item.
    static var itemQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    /// What adds the item.
    static func addQuery(_ data: Data) -> [String: Any] {
        var query = itemQuery
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecAttrLabel as String] = "imagen Hugging Face token"
        query[kSecValueData as String] = data
        return query
    }

    public func read() throws -> HuggingFaceToken? {
        var query = Self.itemQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data = result as? Data, let text = String(data: data, encoding: .utf8) else { return nil }
        return try? HuggingFaceToken(validating: text)
    }

    public func save(_ token: HuggingFaceToken) throws {
        try delete()
        let status = SecItemAdd(Self.addQuery(Data(token.value.utf8)) as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func delete() throws {
        let status = SecItemDelete(Self.itemQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
