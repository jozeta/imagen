import Foundation
import Security
import XCTest
@testable import ImagenCore

/// The optional Hugging Face token: validation, storage (in memory here; unit tests never touch the Keychain) and the
/// account's sign-in state. Every token below is a fake made of repeated letters.
@MainActor
final class HuggingFaceAccountTests: XCTestCase {
    /// A well-formed fake token.
    let fake = "hf_" + String(repeating: "a1B2", count: 8) // secret-scan:allow
    let otherFake = "hf_" + String(repeating: "Zz9", count: 10) // secret-scan:allow

    // MARK: - Validation

    func testAWellFormedTokenIsAccepted() throws {
        XCTAssertEqual(try HuggingFaceToken(validating: fake).value, fake)
    }

    func testSurroundingWhitespaceIsTrimmed() throws {
        XCTAssertEqual(try HuggingFaceToken(validating: "  \t\(fake)\n ").value, fake)
    }

    func testMalformedTokensAreRefused() {
        let body = String(repeating: "a1B2", count: 8)
        let refused = [
            "", "hf_", "hf_short", // too short
            "hf_" + String(repeating: "a", count: 19), // 19 characters after the prefix
            "hf_" + String(repeating: "a", count: 201), // too long
            "xx_" + body, "HF_" + body, body, // wrong prefix
            "hf_" + body + " x", "hf_" + body + "\nx", "hf_" + body + "\r\nX-Evil: 1", // space, newline, header
            "hf_" + body + ":", "hf_" + body + "\u{0}", "hf_" + body + "\u{7F}", "hf_" + body + "-", // colon, control
            "hf_" + body + "é", "hf_" + body + "１", // non-ASCII letters and digits
        ]
        for text in refused {
            XCTAssertThrowsError(try HuggingFaceToken(validating: text), text.debugDescription) {
                XCTAssertEqual($0 as? HuggingFaceTokenError, .malformed)
            }
        }
        XCTAssertNoThrow(try HuggingFaceToken(validating: "hf_" + String(repeating: "a", count: 20)))
        XCTAssertNoThrow(try HuggingFaceToken(validating: "hf_" + String(repeating: "9", count: 200)))
    }

    func testATokenNeverShowsInItsDescriptions() throws {
        let token = try HuggingFaceToken(validating: fake)
        let texts = [String(describing: token), String(reflecting: token), "\(token)", dumped(token),
                     String(describing: [token]), String(describing: Optional(token))]
        for text in texts {
            XCTAssertFalse(text.contains("a1B2"), text)
        }
    }

    func testTheTokenErrorNeverCarriesTheText() {
        do {
            _ = try HuggingFaceToken(validating: fake + " ")
            _ = try HuggingFaceToken(validating: fake + ":")
            XCTFail("expected a refusal")
        } catch {
            XCTAssertFalse(String(describing: error).contains("a1B2"))
            XCTAssertFalse(error.localizedDescription.contains("a1B2"))
        }
    }

    // MARK: - Stores

    func testTheInMemoryStoreRoundTripsAndRemoves() throws {
        let store = InMemoryTokenStore()
        XCTAssertNil(try store.read())
        try store.save(try HuggingFaceToken(validating: fake))
        XCTAssertEqual(try store.read()?.value, fake)
        try store.save(try HuggingFaceToken(validating: otherFake))
        XCTAssertEqual(try store.read()?.value, otherFake, "saving replaces")
        try store.delete()
        XCTAssertNil(try store.read())
        XCTAssertNoThrow(try store.delete(), "removing twice is fine")
    }

    /// The Keychain item's attributes, checked without touching the Keychain.
    func testTheKeychainItemIsThisDeviceOnlyAndNotSynchronized() {
        let query = KeychainTokenStore.itemQuery
        XCTAssertEqual(query[kSecClass as String] as? String, kSecClassGenericPassword as String)
        XCTAssertEqual(query[kSecAttrService as String] as? String, "io.github.jozeta.imagen.huggingface")
        XCTAssertEqual(query[kSecAttrAccount as String] as? String, "token")
        XCTAssertEqual(query[kSecAttrSynchronizable as String] as? Bool, false)
        let added = KeychainTokenStore.addQuery(Data("x".utf8))
        XCTAssertEqual(added[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertEqual(added[kSecAttrSynchronizable as String] as? Bool, false)
        XCTAssertEqual(added[kSecValueData as String] as? Data, Data("x".utf8))
    }

    // MARK: - The account

    func testAnAccountStartsSignedInFromAStoredTokenWithoutARequest() async throws {
        let store = InMemoryTokenStore()
        try store.save(try HuggingFaceToken(validating: fake))
        let checks = CheckCounter()
        let account = HuggingFaceAccount(store: store) { _ in await checks.count(); return .rejected }
        XCTAssertEqual(account.status, .signedIn(name: nil))
        XCTAssertEqual(account.statusText, "Signed in")
        XCTAssertEqual(account.tokenProvider(), fake)
        XCTAssertTrue(account.isSignedIn)

        let signedOut = HuggingFaceAccount(store: InMemoryTokenStore()) { _ in await checks.count(); return .rejected }
        XCTAssertEqual(signedOut.status, .signedOut)
        XCTAssertEqual(signedOut.statusText, "Not signed in. Only needed for models marked 'Needs account'.")
        XCTAssertNil(signedOut.tokenProvider())
        let made = await checks.calls
        XCTAssertEqual(made, 0, "no network at launch")
    }

    func testSaveChecksTheTokenThenStoresIt() async throws {
        let store = InMemoryTokenStore()
        let account = HuggingFaceAccount(store: store) { _ in .accepted(name: "someone") }
        let message = await account.save("  \(fake)\n")
        XCTAssertNil(message)
        XCTAssertEqual(account.status, .signedIn(name: "someone"))
        XCTAssertEqual(account.statusText, "Signed in as someone")
        XCTAssertEqual(try store.read()?.value, fake)
    }

    func testAMalformedTokenIsNeitherCheckedNorSaved() async throws {
        let store = InMemoryTokenStore()
        let checks = CheckCounter()
        let account = HuggingFaceAccount(store: store) { _ in await checks.count(); return .accepted(name: nil) }
        let message = await account.save("hf_ab cd")
        XCTAssertEqual(message, HuggingFaceAccount.malformedMessage)
        XCTAssertNil(try store.read())
        XCTAssertEqual(account.status, .signedOut)
        let made = await checks.calls
        XCTAssertEqual(made, 0)
    }

    func testARejectedTokenIsNotSaved() async throws {
        let store = InMemoryTokenStore()
        let account = HuggingFaceAccount(store: store) { _ in .rejected }
        let message = await account.save(fake)
        XCTAssertEqual(message, "Hugging Face didn't accept this token.")
        XCTAssertNil(try store.read())
        XCTAssertEqual(account.status, .signedOut)
    }

    func testATokenThatCouldNotBeCheckedIsSavedAnyway() async throws {
        let store = InMemoryTokenStore()
        let account = HuggingFaceAccount(store: store) { _ in .unreachable }
        let message = await account.save(fake)
        XCTAssertEqual(message, "Couldn't check the token now.")
        XCTAssertEqual(try store.read()?.value, fake)
        XCTAssertEqual(account.status, .signedIn(name: nil))
    }

    func testRemoveDeletesTheToken() async throws {
        let store = InMemoryTokenStore()
        let account = HuggingFaceAccount(store: store) { _ in .accepted(name: "someone") }
        _ = await account.save(fake)
        XCTAssertNil(account.remove())
        XCTAssertNil(try store.read())
        XCTAssertEqual(account.status, .signedOut)
        XCTAssertNil(account.tokenProvider())
    }

    func testAStoreThatFailsSaysSoWithoutTheToken() async throws {
        let account = HuggingFaceAccount(store: FailingTokenStore()) { _ in .accepted(name: nil) }
        let message = await account.save(fake)
        XCTAssertEqual(message, HuggingFaceAccount.keychainMessage)
        XCTAssertEqual(account.status, .signedOut)
        XCTAssertEqual(account.remove(), HuggingFaceAccount.keychainMessage)
    }

    private func dumped(_ value: Any) -> String {
        var text = ""
        dump(value, to: &text)
        return text
    }
}

/// Counts whoami checks.
actor CheckCounter {
    private(set) var calls = 0
    func count() { calls += 1 }
}

/// A store whose every operation fails, as a locked or broken Keychain does.
struct FailingTokenStore: TokenStore {
    struct Failure: Error {}
    func read() throws -> HuggingFaceToken? { throw Failure() }
    func save(_ token: HuggingFaceToken) throws { throw Failure() }
    func delete() throws { throw Failure() }
}
