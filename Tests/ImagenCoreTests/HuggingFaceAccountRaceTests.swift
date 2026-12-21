import Foundation
import XCTest
@testable import ImagenCore

/// The account at launch and under concurrent Saves, Removes, refreshes and download reads. In-memory and fake stores
/// only; unit tests never touch the Keychain. Every token below is a fake made of repeated letters.
@MainActor
final class HuggingFaceAccountRaceTests: XCTestCase {
    let fake = "hf_" + String(repeating: "a1B2", count: 8) // secret-scan:allow
    let otherFake = "hf_" + String(repeating: "Zz9", count: 10) // secret-scan:allow

    /// The write count is never behind a lock held across Keychain calls: reading it while a save is stuck (say, on a
    /// Keychain prompt) returns at once.
    func testTheWriteCountDoesNotWaitForAKeychainCall() async throws {
        let store = BlockingSaveTokenStore()
        let account = HuggingFaceAccount(store: store) { _ in .accepted(name: nil) }
        let saving = Task { await account.save(fake) }
        while store.saveStarted.wait(timeout: .now()) == .timedOut { try await Task.sleep(for: .milliseconds(1)) }

        let answered = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = account.tokenWrites
            _ = account.tokenProvider()
            answered.signal()
        }
        XCTAssertEqual(answered.wait(timeout: .now() + 1), .success, "blocked behind the save")
        store.finishSave.signal()
        _ = await saving.value
        XCTAssertEqual(account.tokenWrites, 1)
    }

    func testOnlyWritesThatChangedTheStoreCount() async throws {
        let store = ThreadRecordingTokenStore()
        let account = HuggingFaceAccount(store: store) { _ in .accepted(name: nil) }
        let removedNothing = await account.remove()
        XCTAssertNil(removedNothing)
        XCTAssertEqual(account.tokenWrites, 0, "nothing was stored")
        _ = await account.save(fake)
        XCTAssertEqual(account.tokenWrites, 1)
        store.failWrites = true
        _ = await account.save(otherFake)
        XCTAssertEqual(account.tokenWrites, 1, "a failed save changed nothing")
        _ = await account.remove()
        XCTAssertEqual(account.tokenWrites, 1, "a failed remove changed nothing")
        store.failWrites = false
        _ = await account.remove()
        XCTAssertEqual(account.tokenWrites, 2)
    }

    /// A download's token read, then Remove: both keychains end up empty, and the read wrote nothing.
    func testRemoveAfterADownloadsTokenReadLeavesNoToken() async throws {
        let keychain = FakeKeychain()
        keychain.items[.login] = Data(fake.utf8)
        let account = HuggingFaceAccount(store: KeychainTokenStore(api: keychain.api)) { _ in .rejected }
        XCTAssertEqual(account.tokenProvider(), fake)
        XCTAssertTrue(keychain.calls.allSatisfy { $0.hasPrefix("copy:") }, "\(keychain.calls)")
        let removed = await account.remove()
        XCTAssertNil(removed)
        XCTAssertTrue(keychain.items.isEmpty)
        XCTAssertNil(account.tokenProvider())
    }

    func testTheStoreIsNeverUsedOnTheMainThread() async throws {
        let store = ThreadRecordingTokenStore()
        let account = HuggingFaceAccount(store: store) { _ in .accepted(name: nil) }
        await account.refresh()
        _ = await account.save(fake)
        let removed = await account.remove()
        XCTAssertEqual(removed, nil)
        let failing = HuggingFaceAccount(store: store) { _ in .accepted(name: nil) }
        store.failWrites = true
        _ = await failing.save(fake)
        let failedRemoval = await failing.remove()
        XCTAssertEqual(failedRemoval, HuggingFaceAccount.keychainMessage)
        XCTAssertFalse(store.calls.isEmpty)
        XCTAssertFalse(store.calls.contains { $0.onMain }, "\(store.calls)")
    }

    /// A read that started before a save's write must not show "signed out" after the write.
    func testARefreshDuringASaveDoesNotUndoIt() async throws {
        let store = SlowReadTokenStore()
        let gate = CheckGate()
        let account = HuggingFaceAccount(store: store) { _ in await gate.wait() }
        let saving = Task { await account.save(fake) }
        await gate.waitUntilCalled()
        let refreshing = Task { await account.refresh() }
        while store.readStarted.wait(timeout: .now()) == .timedOut { try await Task.sleep(for: .milliseconds(1)) }
        await gate.release(.accepted(name: "someone"))
        try await Task.sleep(for: .milliseconds(50))
        store.finishRead.signal()
        let message = await saving.value
        await refreshing.value
        XCTAssertNil(message)
        XCTAssertEqual(try store.inner.read()?.value, fake)
        XCTAssertEqual(account.status, .signedIn(name: "someone"))
    }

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
        let removed = await account.remove()
        XCTAssertNil(removed)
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
        // The Remove waits behind the read on the store's queue; let the read finish after the Remove was asked for.
        let removing = Task { await account.remove() }
        try await Task.sleep(for: .milliseconds(50))
        store.finishRead.signal()
        let removed = await removing.value
        await refreshing.value
        XCTAssertNil(removed)
        XCTAssertEqual(account.status, .signedOut)
        XCTAssertNil(try store.inner.read())
    }

    func testAFailedSaveShowsWhatIsReallyStored() async throws {
        let store = ReadOnlyTokenStore()
        try store.inner.save(try HuggingFaceToken(validating: fake))
        let account = HuggingFaceAccount(store: store) { _ in .accepted(name: "someone") }
        let message = await account.save(otherFake)
        XCTAssertEqual(message, HuggingFaceAccount.keychainMessage)
        XCTAssertEqual(account.status, .signedIn(name: nil), "the old token is still stored")
    }
}
