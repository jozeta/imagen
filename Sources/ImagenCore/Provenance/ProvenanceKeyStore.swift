import CryptoKit
import Foundation
import Security

/// This Mac's provenance key: made once, then kept. Never written to defaults, files, logs or error text.
public protocol ProvenanceKeyStore: Sendable {
    func key() throws -> SymmetricKey
}

public struct ProvenanceKeyError: Error, Equatable, Sendable {
    public let status: OSStatus

    public init(status: OSStatus) {
        self.status = status
    }
}

/// For tests and screenshot runs: a fixed key, nothing kept.
public struct InMemoryProvenanceKeyStore: ProvenanceKeyStore {
    private let stored: SymmetricKey
    public init(key: SymmetricKey = SymmetricKey(size: .bits256)) { stored = key }
    public func key() throws -> SymmetricKey { stored }
}

/// 32 random bytes as one generic password (service `io.github.jozeta.imagen.provenance`, account `key`), never
/// synchronized: in the data protection keychain when the build can use it, else the login keychain (as
/// `KeychainTokenStore`). Made on first use (two first uses at once share the one that was added first); a stored item
/// of another length is refused, never replaced.
public struct KeychainProvenanceKeyStore: ProvenanceKeyStore {
    static let service = "io.github.jozeta.imagen.provenance"
    static let account = "key"
    private let api: KeychainAPI

    public init(api: KeychainAPI = .system) { self.api = api }

    private static func query(dataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecAttrSynchronizable as String: false]
        if dataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    public func key() throws -> SymmetricKey {
        if let stored = try read() { return stored }
        return try make()
    }

    /// The stored key from either keychain; nil when there is none.
    private func read() throws -> SymmetricKey? {
        for dataProtection in [true, false] {
            var query = Self.query(dataProtection: dataProtection)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            let (status, data) = api.copy(query)
            switch status {
            case errSecSuccess:
                guard let data, data.count == 32 else { throw ProvenanceKeyError(status: errSecDecode) }
                return SymmetricKey(data: data)
            case errSecItemNotFound, errSecMissingEntitlement:
                continue
            default:
                throw ProvenanceKeyError(status: status)
            }
        }
        return nil
    }

    private func make() throws -> SymmetricKey {
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        for dataProtection in [true, false] {
            var query = Self.query(dataProtection: dataProtection)
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            query[kSecAttrLabel as String] = "imagen provenance key"
            query[kSecValueData as String] = data
            let status = api.add(query)
            if status == errSecSuccess { return key }
            // Another first use added one meanwhile: use that.
            if status == errSecDuplicateItem, let stored = try read() { return stored }
            if status != errSecMissingEntitlement { throw ProvenanceKeyError(status: status) }
        }
        throw ProvenanceKeyError(status: errSecMissingEntitlement)
    }
}
