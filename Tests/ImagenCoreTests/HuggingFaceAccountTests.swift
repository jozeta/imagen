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

    // MARK: - The account

    func testAnAccountStartsSignedInFromAStoredTokenWithoutARequest() async throws {
        let store = InMemoryTokenStore()
        try store.save(try HuggingFaceToken(validating: fake))
        let checks = CheckCounter()
        let account = HuggingFaceAccount(store: store) { _ in await checks.count(); return .rejected }
        await account.refresh()
        XCTAssertEqual(account.status, .signedIn(name: nil))
        XCTAssertEqual(account.statusText, "Signed in")
        XCTAssertEqual(account.tokenProvider(), fake)
        XCTAssertTrue(account.isSignedIn)

        let signedOut = HuggingFaceAccount(store: InMemoryTokenStore()) { _ in await checks.count(); return .rejected }
        await signedOut.refresh()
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
        await account.refresh()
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
        await account.refresh()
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
        await account.refresh()
        XCTAssertEqual(account.status, .signedOut, "an unreadable store sends no token, so it counts as signed out")
    }

    // MARK: - Launch and races

    func testLaunchDoesNotReadTheStore() async throws {
        let store = CountingTokenStore()
        try store.inner.save(try HuggingFaceToken(validating: fake))
        let account = HuggingFaceAccount(store: store) { _ in .rejected }
        XCTAssertEqual(account.status, .unknown)
        XCTAssertFalse(account.isSignedIn)
        XCTAssertFalse(account.isSignedOut)
        XCTAssertEqual(store.reads, 0)
        await account.refresh()
        XCTAssertEqual(store.reads, 1)
        XCTAssertEqual(account.status, .signedIn(name: nil))
    }

    func testRemoveDuringACheckWins() async throws {
        let store = InMemoryTokenStore()
        let gate = CheckGate()
        let account = HuggingFaceAccount(store: store) { _ in await gate.wait() }
        let saving = Task { await account.save(fake) }
        await gate.waitUntilCalled()
        XCTAssertTrue(account.isChecking)
        XCTAssertNil(account.remove())
        XCTAssertFalse(account.isChecking)
        await gate.release(.accepted(name: "late"))
        _ = await saving.value
        XCTAssertNil(try store.read(), "the late check must not write the token back")
        XCTAssertEqual(account.status, .signedOut)
        XCTAssertFalse(account.isChecking)
    }

    func testALaterSaveWinsOverAnEarlierSlowerOne() async throws {
        let store = InMemoryTokenStore()
        let gate = CheckGate()
        let slowFirst = SlowFirstChecker(gate: gate)
        let account = HuggingFaceAccount(store: store) { await slowFirst.check($0) }
        let first = Task { await account.save(fake) }
        await gate.waitUntilCalled()
        let second = await account.save(otherFake)
        XCTAssertNil(second)
        await gate.release(.accepted(name: "first"))
        _ = await first.value
        XCTAssertEqual(try store.read()?.value, otherFake)
        XCTAssertEqual(account.status, .signedIn(name: "second"))
        XCTAssertFalse(account.isChecking)
    }

    func testARefreshStartedBeforeARemoveDoesNotUndoIt() async throws {
        let store = SlowReadTokenStore()
        try store.inner.save(try HuggingFaceToken(validating: fake))
        let account = HuggingFaceAccount(store: store) { _ in .rejected }
        let refreshing = Task { await account.refresh() }
        // Not a blocking wait: the refresh task needs the main actor to start its read.
        while store.readStarted.wait(timeout: .now()) == .timedOut { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertNil(account.remove())
        store.finishRead.signal()
        await refreshing.value
        XCTAssertEqual(account.status, .signedOut)
    }

    func testAFailedSaveShowsWhatIsReallyStored() async throws {
        let store = ReadOnlyTokenStore()
        try store.inner.save(try HuggingFaceToken(validating: fake))
        let account = HuggingFaceAccount(store: store) { _ in .accepted(name: "someone") }
        let message = await account.save(otherFake)
        XCTAssertEqual(message, HuggingFaceAccount.keychainMessage)
        XCTAssertEqual(account.status, .signedIn(name: nil), "the old token is still stored")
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

/// Counts reads of an in-memory store.
final class CountingTokenStore: TokenStore, @unchecked Sendable {
    let inner = InMemoryTokenStore()
    private let lock = NSLock()
    private var count = 0
    var reads: Int { lock.withLock { count } }
    func read() throws -> HuggingFaceToken? {
        lock.withLock { count += 1 }
        return try inner.read()
    }
    func save(_ token: HuggingFaceToken) throws { try inner.save(token) }
    func delete() throws { try inner.delete() }
}

/// A store whose reads block until `finishRead` is signalled.
final class SlowReadTokenStore: TokenStore, @unchecked Sendable {
    let inner = InMemoryTokenStore()
    let readStarted = DispatchSemaphore(value: 0)
    let finishRead = DispatchSemaphore(value: 0)
    func read() throws -> HuggingFaceToken? {
        let token = try inner.read()
        readStarted.signal()
        finishRead.wait()
        return token
    }
    func save(_ token: HuggingFaceToken) throws { try inner.save(token) }
    func delete() throws { try inner.delete() }
}

/// A store that reads but refuses to save (as a Keychain that fails to update).
final class ReadOnlyTokenStore: TokenStore, @unchecked Sendable {
    struct Failure: Error {}
    let inner = InMemoryTokenStore()
    func read() throws -> HuggingFaceToken? { try inner.read() }
    func save(_ token: HuggingFaceToken) throws { throw Failure() }
    func delete() throws { try inner.delete() }
}

/// A checker that waits until the test releases it with a result.
actor CheckGate {
    private var waiting: CheckedContinuation<HuggingFaceWhoAmI.Result, Never>?
    private var calledWaiters: [CheckedContinuation<Void, Never>] = []
    private var called = false

    func wait() async -> HuggingFaceWhoAmI.Result {
        called = true
        calledWaiters.forEach { $0.resume() }
        calledWaiters = []
        return await withCheckedContinuation { waiting = $0 }
    }

    func waitUntilCalled() async {
        if called { return }
        await withCheckedContinuation { calledWaiters.append($0) }
    }

    func release(_ result: HuggingFaceWhoAmI.Result) {
        waiting?.resume(returning: result)
        waiting = nil
    }
}

/// The first check waits on the gate; later ones answer at once with the name "second".
actor SlowFirstChecker {
    let gate: CheckGate
    private var calls = 0
    init(gate: CheckGate) { self.gate = gate }
    func check(_ token: HuggingFaceToken) async -> HuggingFaceWhoAmI.Result {
        calls += 1
        if calls == 1 { return await gate.wait() }
        return .accepted(name: "second")
    }
}
