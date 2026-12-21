import Foundation
import Security
import XCTest
@testable import ImagenCore

/// The Keychain store's calls, made against a fake Keychain: unit tests never touch the real one. "dp" is the data
/// protection keychain, "login" the file-based login keychain.
final class KeychainTokenStoreTests: XCTestCase {
    let fake = "hf_" + String(repeating: "Kc4", count: 9) // secret-scan:allow
    let older = "hf_" + String(repeating: "Ol8", count: 9) // secret-scan:allow

    func token(_ text: String) throws -> HuggingFaceToken { try HuggingFaceToken(validating: text) }

    // MARK: - Data protection keychain available

    func testSavingUpdatesAnExistingItemInPlace() throws {
        let keychain = FakeKeychain()
        keychain.items[.dataProtection] = Data(older.utf8)
        try KeychainTokenStore(api: keychain.api).save(try token(fake))
        XCTAssertEqual(keychain.items[.dataProtection], Data(fake.utf8))
        XCTAssertTrue(keychain.calls.contains("update:dp"))
        XCTAssertFalse(keychain.calls.contains("delete:dp"))
        XCTAssertFalse(keychain.calls.contains("add:dp"))
    }

    func testSavingAddsWhenThereIsNoItem() throws {
        let keychain = FakeKeychain()
        let store = KeychainTokenStore(api: keychain.api)
        try store.save(try token(fake))
        XCTAssertEqual(keychain.items[.dataProtection], Data(fake.utf8))
        XCTAssertEqual(keychain.lastAdd?[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertEqual(keychain.lastAdd?[kSecUseDataProtectionKeychain as String] as? Bool, true)
        XCTAssertEqual(try store.read()?.value, fake)
    }

    func testAFailedUpdateKeepsTheOldToken() throws {
        let keychain = FakeKeychain()
        keychain.items[.dataProtection] = Data(older.utf8)
        keychain.failUpdate = errSecInteractionNotAllowed
        XCTAssertThrowsError(try KeychainTokenStore(api: keychain.api).save(try token(fake)))
        XCTAssertEqual(keychain.items[.dataProtection], Data(older.utf8))
    }

    func testSavingRemovesAnOldLoginKeychainCopy() throws {
        let keychain = FakeKeychain()
        keychain.items[.login] = Data(older.utf8)
        try KeychainTokenStore(api: keychain.api).save(try token(fake))
        XCTAssertEqual(keychain.items[.dataProtection], Data(fake.utf8))
        XCTAssertNil(keychain.items[.login])
    }

    /// Reading never writes: downloads read the token off the store's queue, so a read that moved the item could
    /// bring it back after a Remove.
    func testReadingNeverWrites() throws {
        let keychain = FakeKeychain()
        keychain.items[.login] = Data(older.utf8)
        let store = KeychainTokenStore(api: keychain.api)
        XCTAssertEqual(try store.read()?.value, older)
        XCTAssertTrue(keychain.calls.allSatisfy { $0.hasPrefix("copy:") }, "\(keychain.calls)")
        XCTAssertEqual(keychain.items[.login], Data(older.utf8))
        XCTAssertNil(keychain.items[.dataProtection])
    }

    func testMigratingMovesALoginKeychainItemIntoTheDataProtectionKeychain() throws {
        let keychain = FakeKeychain()
        keychain.items[.login] = Data(older.utf8)
        let store = KeychainTokenStore(api: keychain.api)
        try store.migrateIfNeeded()
        XCTAssertEqual(keychain.items[.dataProtection], Data(older.utf8))
        XCTAssertNil(keychain.items[.login])
        XCTAssertEqual(keychain.lastAdd?[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertEqual(try store.read()?.value, older)

        let loginOnly = FakeKeychain()
        loginOnly.dataProtectionAvailable = false
        loginOnly.items[.login] = Data(older.utf8)
        try KeychainTokenStore(api: loginOnly.api).migrateIfNeeded()
        XCTAssertEqual(loginOnly.items[.login], Data(older.utf8), "nowhere to move it without the entitlement")
    }

    func testDeletingRemovesTheItemFromBothKeychains() throws {
        let keychain = FakeKeychain()
        keychain.items[.dataProtection] = Data(fake.utf8)
        keychain.items[.login] = Data(older.utf8)
        let store = KeychainTokenStore(api: keychain.api)
        try store.delete()
        XCTAssertTrue(keychain.items.isEmpty)
        XCTAssertNoThrow(try store.delete(), "nothing to delete is fine")
    }

    func testDeletingAnItemOnlyInTheLoginKeychain() throws {
        let keychain = FakeKeychain()
        keychain.items[.login] = Data(older.utf8)
        try KeychainTokenStore(api: keychain.api).delete()
        XCTAssertNil(keychain.items[.login])
    }

    func testOtherErrorsAreNotRetriedElsewhere() {
        let keychain = FakeKeychain()
        keychain.failCopy = errSecInteractionNotAllowed
        XCTAssertThrowsError(try KeychainTokenStore(api: keychain.api).read())
        XCTAssertEqual(keychain.calls, ["copy:dp"])
    }

    // MARK: - Without the entitlement (login keychain only)

    func testWithoutTheEntitlementItUsesTheLoginKeychain() throws {
        let keychain = FakeKeychain()
        keychain.dataProtectionAvailable = false
        let store = KeychainTokenStore(api: keychain.api)
        XCTAssertNil(try store.read())
        try store.save(try token(fake))
        XCTAssertEqual(keychain.items[.login], Data(fake.utf8))
        XCTAssertNil(keychain.items[.dataProtection])
        XCTAssertEqual(try store.read()?.value, fake)
        try store.delete()
        XCTAssertNil(keychain.items[.login])
        XCTAssertNoThrow(try store.delete())
    }

    /// An item someone else put in the login keychain (with an access list of their choosing) is replaced by a fresh
    /// one, never updated, so the token never goes into their item.
    func testAPlantedLoginItemIsReplacedNotUpdated() throws {
        let keychain = FakeKeychain()
        keychain.dataProtectionAvailable = false
        keychain.items[.login] = Data("planted".utf8)
        try KeychainTokenStore(api: keychain.api).save(try token(fake))
        XCTAssertFalse(keychain.calls.contains("update:login"))
        XCTAssertEqual(Array(keychain.calls.filter { $0.hasSuffix(":login") }.suffix(2)), ["delete:login", "add:login"])
        XCTAssertEqual(keychain.items[.login], Data(fake.utf8))
    }

    func testTheItemQueries() {
        let query = KeychainTokenStore.itemQuery(dataProtection: true)
        XCTAssertEqual(query[kSecClass as String] as? String, kSecClassGenericPassword as String)
        XCTAssertEqual(query[kSecAttrService as String] as? String, "io.github.jozeta.imagen.huggingface")
        XCTAssertEqual(query[kSecAttrAccount as String] as? String, "token")
        XCTAssertEqual(query[kSecAttrSynchronizable as String] as? Bool, false)
        XCTAssertEqual(query[kSecUseDataProtectionKeychain as String] as? Bool, true)
        XCTAssertNil(KeychainTokenStore.itemQuery(dataProtection: false)[kSecUseDataProtectionKeychain as String])
    }
}

/// A Keychain in memory: one item per keychain, with failures on request. Calls are recorded as "<call>:dp|login".
final class FakeKeychain: @unchecked Sendable {
    enum Kind: Hashable { case dataProtection, login }

    var items: [Kind: Data] = [:]
    var calls: [String] = []
    var dataProtectionAvailable = true
    var failUpdate: OSStatus?
    var failCopy: OSStatus?
    var lastAdd: [String: Any]?

    private func kind(_ query: [String: Any]) -> Kind {
        query[kSecUseDataProtectionKeychain as String] as? Bool == true ? .dataProtection : .login
    }

    /// Records the call; nil when the data protection keychain is used without the entitlement.
    private func record(_ name: String, _ query: [String: Any]) -> Kind? {
        let kind = kind(query)
        calls.append("\(name):\(kind == .dataProtection ? "dp" : "login")")
        return kind == .dataProtection && !dataProtectionAvailable ? nil : kind
    }

    var api: KeychainAPI {
        KeychainAPI(copy: { [self] query in
            guard let kind = record("copy", query) else { return (errSecMissingEntitlement, nil) }
            if let failCopy { return (failCopy, nil) }
            return items[kind].map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil)
        }, add: { [self] query in
            guard let kind = record("add", query) else { return errSecMissingEntitlement }
            lastAdd = query
            guard items[kind] == nil else { return errSecDuplicateItem }
            items[kind] = query[kSecValueData as String] as? Data
            return errSecSuccess
        }, update: { [self] query, changes in
            guard let kind = record("update", query) else { return errSecMissingEntitlement }
            if let failUpdate { return failUpdate }
            guard items[kind] != nil else { return errSecItemNotFound }
            items[kind] = changes[kSecValueData as String] as? Data
            return errSecSuccess
        }, delete: { [self] query in
            guard let kind = record("delete", query) else { return errSecMissingEntitlement }
            return items.removeValue(forKey: kind) == nil ? errSecItemNotFound : errSecSuccess
        })
    }
}
