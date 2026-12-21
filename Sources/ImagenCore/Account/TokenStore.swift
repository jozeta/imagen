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
    /// Moves a token an earlier build left in an older place to where this build keeps it. Writes, so only the
    /// account's serial store queue calls it; `read()` never writes.
    func migrateIfNeeded() throws
}

public extension TokenStore {
    func migrateIfNeeded() throws {}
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
/// Where it is kept depends on the build. With an application identifier in the app's signature, it goes in the data
/// protection keychain, where `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` applies (usable only while the Mac is
/// unlocked, never moved to another Mac); saving updates the item in place, so a failed save keeps the old token, and
/// an item an earlier build left in the login keychain is moved over by `migrateIfNeeded()` and removed when saving.
/// `read()` never writes. A build
/// without one (`swift run`, an ad hoc or Developer ID build without a provisioning profile) gets
/// `errSecMissingEntitlement` there and uses the login keychain instead, where that accessibility attribute doesn't
/// apply and macOS may ask for the keychain password when a rebuilt app reads an earlier build's item. There every save
/// deletes the item and adds a fresh one (never an update), so the token never goes into an item someone else planted
/// with an access list of their choosing; a failed add there leaves no token. Remove deletes it from both keychains.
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

    private func copy(dataProtection: Bool) -> (OSStatus, Data?) {
        var query = Self.itemQuery(dataProtection: dataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return api.copy(query)
    }

    private func add(_ data: Data, dataProtection: Bool) -> OSStatus {
        var query = Self.itemQuery(dataProtection: dataProtection)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecAttrLabel as String] = "imagen Hugging Face token"
        query[kSecValueData as String] = data
        return api.add(query)
    }

    private func remove(dataProtection: Bool) -> OSStatus {
        api.delete(Self.itemQuery(dataProtection: dataProtection))
    }

    private static func token(_ data: Data?) -> HuggingFaceToken? {
        guard let data, let text = String(data: data, encoding: .utf8) else { return nil }
        return try? HuggingFaceToken(validating: text)
    }

    /// The data protection keychain's token, else the login keychain's. Never writes.
    public func read() throws -> HuggingFaceToken? {
        let (status, data) = copy(dataProtection: true)
        switch status {
        case errSecSuccess:
            return Self.token(data)
        case errSecItemNotFound, errSecMissingEntitlement:
            let (loginStatus, loginData) = copy(dataProtection: false)
            if loginStatus == errSecItemNotFound { return nil }
            guard loginStatus == errSecSuccess else { throw KeychainError(status: loginStatus) }
            return Self.token(loginData)
        default:
            throw KeychainError(status: status)
        }
    }

    /// Moves an earlier build's login keychain item into the data protection keychain, when that one is usable and
    /// holds none yet.
    public func migrateIfNeeded() throws {
        let (status, _) = copy(dataProtection: true)
        guard status == errSecItemNotFound else { return }
        let (loginStatus, loginData) = copy(dataProtection: false)
        guard loginStatus == errSecSuccess, let token = Self.token(loginData) else { return }
        let added = add(Data(token.value.utf8), dataProtection: true)
        guard added == errSecSuccess else { throw KeychainError(status: added) }
        _ = remove(dataProtection: false)
    }

    public func save(_ token: HuggingFaceToken) throws {
        let data = Data(token.value.utf8)
        var status = api.update(Self.itemQuery(dataProtection: true), [kSecValueData as String: data])
        if status == errSecItemNotFound { status = add(data, dataProtection: true) }
        switch status {
        case errSecSuccess:
            _ = remove(dataProtection: false) // an earlier build's copy
        case errSecMissingEntitlement:
            // Login keychain: never update an item that may not be ours; replace it with a fresh one.
            let removed = remove(dataProtection: false)
            guard removed == errSecSuccess || removed == errSecItemNotFound else { throw KeychainError(status: removed) }
            let added = add(data, dataProtection: false)
            guard added == errSecSuccess else { throw KeychainError(status: added) }
        default:
            throw KeychainError(status: status)
        }
    }

    public func delete() throws {
        let fromDataProtection = remove(dataProtection: true)
        let fromLogin = remove(dataProtection: false)
        for status in [fromDataProtection, fromLogin]
        where status != errSecSuccess && status != errSecItemNotFound && status != errSecMissingEntitlement {
            throw KeychainError(status: status)
        }
    }
}
