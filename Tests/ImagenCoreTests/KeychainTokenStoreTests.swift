import Foundation
import Security
import XCTest
@testable import ImagenCore

/// The Keychain store's calls, made against a fake Keychain: unit tests never touch the real one.
final class KeychainTokenStoreTests: XCTestCase {
    let fake = "hf_" + String(repeating: "Kc4", count: 9) // secret-scan:allow

    func testSavingUpdatesAnExistingItemWithoutDeletingIt() throws {
        let keychain = FakeKeychain()
        keychain.items[true] = Data("old".utf8)
        let store = KeychainTokenStore(api: keychain.api)
        try store.save(try HuggingFaceToken(validating: fake))
        XCTAssertEqual(keychain.items[true], Data(fake.utf8))
        XCTAssertFalse(keychain.calls.contains("delete"))
        XCTAssertFalse(keychain.calls.contains("add"))
    }

    func testSavingAddsWhenThereIsNoItem() throws {
        let keychain = FakeKeychain()
        let store = KeychainTokenStore(api: keychain.api)
        try store.save(try HuggingFaceToken(validating: fake))
        XCTAssertEqual(keychain.calls, ["update", "add"])
        XCTAssertEqual(keychain.items[true], Data(fake.utf8))
        XCTAssertEqual(keychain.lastAdd?[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertEqual(keychain.lastAdd?[kSecUseDataProtectionKeychain as String] as? Bool, true)
        XCTAssertEqual(try store.read()?.value, fake)
    }

    func testAFailedUpdateKeepsTheOldToken() throws {
        let keychain = FakeKeychain()
        keychain.items[true] = Data("old".utf8)
        keychain.failUpdate = errSecInteractionNotAllowed
        let store = KeychainTokenStore(api: keychain.api)
        XCTAssertThrowsError(try store.save(try HuggingFaceToken(validating: fake)))
        XCTAssertEqual(keychain.items[true], Data("old".utf8))
    }

    func testWithoutTheEntitlementItFallsBackToTheLoginKeychain() throws {
        let keychain = FakeKeychain()
        keychain.dataProtectionAvailable = false
        let store = KeychainTokenStore(api: keychain.api)
        XCTAssertNil(try store.read())
        try store.save(try HuggingFaceToken(validating: fake))
        XCTAssertEqual(keychain.items[false], Data(fake.utf8))
        XCTAssertNil(keychain.items[true])
        XCTAssertEqual(try store.read()?.value, fake)
        try store.delete()
        XCTAssertNil(keychain.items[false])
        XCTAssertNoThrow(try store.delete())
    }

    func testOtherErrorsAreNotRetriedElsewhere() {
        let keychain = FakeKeychain()
        keychain.failCopy = errSecInteractionNotAllowed
        let store = KeychainTokenStore(api: keychain.api)
        XCTAssertThrowsError(try store.read())
        XCTAssertEqual(keychain.calls, ["copy"])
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

/// A Keychain in memory: one item per keychain kind (data protection or not), with failures on request.
final class FakeKeychain: @unchecked Sendable {
    var items: [Bool: Data] = [:]
    var calls: [String] = []
    var dataProtectionAvailable = true
    var failUpdate: OSStatus?
    var failCopy: OSStatus?
    var lastAdd: [String: Any]?

    private func kind(_ query: [String: Any]) -> Bool? {
        let dataProtection = query[kSecUseDataProtectionKeychain as String] as? Bool == true
        return dataProtection && !dataProtectionAvailable ? nil : dataProtection
    }

    var api: KeychainAPI {
        KeychainAPI(copy: { [self] query in
            calls.append("copy")
            if let failCopy { return (failCopy, nil) }
            guard let kind = kind(query) else { return (errSecMissingEntitlement, nil) }
            return items[kind].map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil)
        }, add: { [self] query in
            calls.append("add")
            lastAdd = query
            guard let kind = kind(query) else { return errSecMissingEntitlement }
            items[kind] = query[kSecValueData as String] as? Data
            return errSecSuccess
        }, update: { [self] query, changes in
            calls.append("update")
            if let failUpdate { return failUpdate }
            guard let kind = kind(query) else { return errSecMissingEntitlement }
            guard items[kind] != nil else { return errSecItemNotFound }
            items[kind] = changes[kSecValueData as String] as? Data
            return errSecSuccess
        }, delete: { [self] query in
            calls.append("delete")
            guard let kind = kind(query) else { return errSecMissingEntitlement }
            return items.removeValue(forKey: kind) == nil ? errSecItemNotFound : errSecSuccess
        })
    }
}
