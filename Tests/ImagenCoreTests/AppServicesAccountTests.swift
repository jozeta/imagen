import Foundation
import XCTest
@testable import ImagenCore

/// Models marked "Needs account": downloadable only when signed in to Hugging Face, with the user's own token.
extension AppServicesTests {
    static let accountToken = "hf_" + String(repeating: "Ab3", count: 9) // secret-scan:allow

    /// The fixture with its bf16 model marked `needsAccount`.
    func gatedFixture() throws -> (Fixture, ModelVariant) {
        let fixture = try makeFixture()
        var variants = fixture.catalog.variants
        variants[2].needsAccount = true
        let catalog = try ModelCatalog(components: fixture.catalog.components, variants: variants)
        let gated = Fixture(catalog: catalog, contents: fixture.contents, store: fixture.store, output: fixture.output,
                            historyFile: fixture.historyFile)
        return (gated, variants[2])
    }

    func signedInAccount() async throws -> HuggingFaceAccount {
        let store = InMemoryTokenStore()
        try store.save(try HuggingFaceToken(validating: Self.accountToken))
        let account = HuggingFaceAccount(store: store) { _ in .unreachable }
        await account.refresh()
        return account
    }

    func testAGatedModelNeedsSigningInFirst() async throws {
        let (fixture, gated) = try gatedFixture()
        StubProtocol.reset { _ in .body(status: 500, data: Data()) }
        let services = makeServices(fixture)
        await services.account.refresh()
        XCTAssertFalse(services.account.isSignedIn)
        XCTAssertEqual(services.modelRows.first { $0.id == gated.id }?.action, .needsAccount)
        XCTAssertThrowsError(try services.download(gated)) { XCTAssertEqual($0 as? SettingsError, .needsAccount) }
        XCTAssertTrue(services.downloads.isEmpty)
        XCTAssertEqual(StudioState.message(for: SettingsError.needsAccount),
                       "Sign in to Hugging Face in Settings → General to download this model.")
    }

    func testSignedInAGatedModelDownloadsWithTheToken() async throws {
        let (fixture, gated) = try gatedFixture()
        let contents = fixture.contents
        StubProtocol.reset { request in .body(status: 200, data: contents[request.url!.lastPathComponent] ?? Data()) }
        let services = makeServices(fixture, account: try await signedInAccount())
        let row = try XCTUnwrap(services.modelRows.first { $0.id == gated.id })
        XCTAssertEqual(row.action, .download(bytes: Int64(contents["weights-2.bin"]!.count)))
        XCTAssertTrue(row.badges.contains(.needsAccount))

        try services.download(gated)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertEqual(services.installed.map(\.id), [gated.id])
        XCTAssertEqual(StubProtocol.requests.count, 1)
        XCTAssertEqual(StubProtocol.requests.first?.headers["Authorization"], "Bearer \(Self.accountToken)")
    }

    func testARefusedGatedDownloadOffersTheModelPage() async throws {
        let (fixture, gated) = try gatedFixture()
        StubProtocol.reset { _ in .body(status: 403, data: Data()) }
        let services = makeServices(fixture, account: try await signedInAccount())
        try services.download(gated)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertEqual(services.downloadFailure(for: gated),
                       "This model needs you to accept its terms on Hugging Face. Open the model page, accept, then "
                           + "try again.")
        XCTAssertEqual(services.modelPage(for: gated)?.absoluteString, "https://huggingface.co/org/repo")

        // A new attempt clears the page with the message.
        StubProtocol.reset { _ in .stall(status: 200, data: Data()) }
        try services.download(gated)
        XCTAssertNil(services.modelPage(for: gated))
        services.cancelDownload(gated)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
    }

    func testSigningOutTurnsAGatedModelBackToNeedsAccount() async throws {
        let (fixture, gated) = try gatedFixture()
        let services = makeServices(fixture, account: try await signedInAccount())
        XCTAssertNotEqual(services.modelRows.first { $0.id == gated.id }?.action, .needsAccount)
        let removed = await services.account.remove()
        XCTAssertNil(removed)
        XCTAssertEqual(services.modelRows.first { $0.id == gated.id }?.action, .needsAccount)
        XCTAssertThrowsError(try services.download(gated)) { XCTAssertEqual($0 as? SettingsError, .needsAccount) }
    }

    func testTheBannerAsksToSignInForAGatedModel() async throws {
        let (fixture, gated) = try gatedFixture()
        let signedOut = makeServices(fixture)
        await signedOut.account.refresh()
        let banner = signedOut.banner(for: .generate, reason: .noModel(recommended: gated))
        XCTAssertEqual(banner.action, .signIn)
        XCTAssertEqual(banner.message, "Generate Image needs \(gated.displayName), which needs a Hugging Face "
                           + "account. Sign in to Hugging Face in Settings → General, then download it.")

        let signedIn = makeServices(fixture, account: try await signedInAccount())
        XCTAssertEqual(signedIn.banner(for: .generate, reason: .noModel(recommended: gated)).action, .download(gated))
    }

    /// Before the Keychain is read (launch), a gated download reads it first, off the main actor.
    func testAGatedDownloadBeforeTheStoreIsReadReadsItFirst() async throws {
        let (fixture, gated) = try gatedFixture()
        StubProtocol.reset { _ in .body(status: 500, data: Data()) }
        let services = makeServices(fixture)
        XCTAssertEqual(services.account.status, .unknown)
        XCTAssertNoThrow(try services.download(gated))
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertEqual(services.account.status, .signedOut)
        XCTAssertEqual(services.downloadFailure(for: gated),
                       "Sign in to Hugging Face in Settings → General to download this model.")
        XCTAssertTrue(StubProtocol.requests.isEmpty)

        let store = InMemoryTokenStore()
        try store.save(try HuggingFaceToken(validating: Self.accountToken))
        let contents = fixture.contents
        StubProtocol.reset { request in .body(status: 200, data: contents[request.url!.lastPathComponent] ?? Data()) }
        let signedIn = makeServices(fixture, account: HuggingFaceAccount(store: store) { _ in .unreachable })
        try signedIn.download(gated)
        try await waitFor({ signedIn.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertEqual(signedIn.account.status, .signedIn(name: nil))
        XCTAssertEqual(signedIn.installed.map(\.id), [gated.id])
    }

    func testRemovingTheTokenStopsGatedDownloadsOnly() async throws {
        let (fixture, gated) = try gatedFixture()
        StubProtocol.reset { _ in .stall(status: 200, data: Data()) }
        let services = makeServices(fixture, account: try await signedInAccount())
        let ungated = fixture.catalog.variants[0]
        try services.download(gated)
        try services.download(ungated)
        try await waitFor({ StubProtocol.requests.count == 2 }, timeout: .seconds(5))

        let removed = await services.account.remove()
        XCTAssertNil(removed)
        try await waitFor({ services.downloads[gated.id] == nil }, timeout: .seconds(5))
        XCTAssertNotNil(services.downloads[ungated.id], "a public model's download carries no token and goes on")
        XCTAssertNil(services.downloadFailure(for: gated), "a cancel is not a failure")

        services.cancelDownload(ungated)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
    }

    /// The token went missing behind the account's back (another app, a reset Keychain): the refusal asks to sign in
    /// again, and the account reads the store again so Settings and the banner say "Sign in".
    func testARefusalWithoutATokenSaysSignInAndRereadsTheAccount() async throws {
        let (fixture, gated) = try gatedFixture()
        StubProtocol.reset { _ in .body(status: 401, data: Data()) }
        let store = InMemoryTokenStore()
        try store.save(try HuggingFaceToken(validating: Self.accountToken))
        let account = HuggingFaceAccount(store: store) { _ in .unreachable }
        await account.refresh()
        let services = makeServices(fixture, account: account)
        try store.delete()

        try services.download(gated)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertEqual(services.downloadFailure(for: gated),
                       "Hugging Face didn't accept your token, or imagen couldn't read it. Sign in again in Settings → General.")
        try await waitFor({ services.account.status == .signedOut }, timeout: .seconds(5))
        XCTAssertTrue(services.needsSignInAgain(for: gated))
        XCTAssertEqual(services.modelRows.first { $0.id == gated.id }?.action, .needsAccount)
        XCTAssertEqual(services.banner(for: .generate, reason: .noModel(recommended: gated)).action, .signIn)
    }

    func testTheSignInBannerStillOffersTheModelsTab() async throws {
        let (fixture, gated) = try gatedFixture()
        let services = makeServices(fixture)
        await services.account.refresh()
        let signIn = services.banner(for: .generate, reason: .noModel(recommended: gated))
        XCTAssertEqual(signIn.action, .signIn)
        XCTAssertTrue(signIn.offersModelsSettings)
        XCTAssertTrue(services.banner(for: .generate, reason: .noModel(recommended: fixture.catalog.variants[0]))
            .offersModelsSettings)
        XCTAssertFalse(services.banner(for: .generate, reason: .unsupportedMac).offersModelsSettings)
    }

    /// A token Hugging Face no longer accepts (revoked): the download asks to sign in again, with a way to Settings →
    /// General, and the account shows what is really stored (the old token, still signed in until it is replaced).
    func testARejectedTokenOffersSigningInAgain() async throws {
        let (fixture, gated) = try gatedFixture()
        StubProtocol.reset { _ in .body(status: 401, data: Data()) }
        let account = try await signedInAccount()
        let services = makeServices(fixture, account: account)
        try services.download(gated)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertEqual(services.downloadFailure(for: gated),
                       "Hugging Face didn't accept your token, or imagen couldn't read it. Sign in again in Settings → "
                           + "General.")
        XCTAssertTrue(services.needsSignInAgain(for: gated))
        XCTAssertNil(services.modelPage(for: gated))
        await account.refresh()
        XCTAssertEqual(account.status, .signedIn(name: nil))

        StubProtocol.reset { _ in .stall(status: 200, data: Data()) }
        try services.download(gated)
        XCTAssertFalse(services.needsSignInAgain(for: gated), "a new attempt clears it")
        services.cancelDownload(gated)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
    }

    /// Refused once, then a new token is saved: the sign-in prompts and their message go, and Download is back.
    func testSavingANewTokenClearsTheSignInPrompts() async throws {
        let (fixture, gated) = try gatedFixture()
        StubProtocol.reset { _ in .body(status: 401, data: Data()) }
        let account = try await signedInAccount()
        let services = makeServices(fixture, account: account)
        try services.download(gated)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertTrue(services.needsSignInAgain(for: gated))

        let newer = "hf_" + String(repeating: "Sv2", count: 9) // secret-scan:allow
        _ = await account.save(newer)
        XCTAssertFalse(services.needsSignInAgain(for: gated))
        XCTAssertNil(services.downloadFailure(for: gated))
        XCTAssertEqual(services.modelRows.first { $0.id == gated.id }?.action,
                       .download(bytes: Int64(fixture.contents["weights-2.bin"]!.count)))
        XCTAssertEqual(services.banner(for: .generate, reason: .noModel(recommended: gated)).action, .download(gated))
    }

    func testRemovingTheTokenClearsTheSignInPrompts() async throws {
        let (fixture, gated) = try gatedFixture()
        StubProtocol.reset { _ in .body(status: 401, data: Data()) }
        let account = try await signedInAccount()
        let services = makeServices(fixture, account: account)
        try services.download(gated)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        let removed = await account.remove()
        XCTAssertNil(removed)
        XCTAssertFalse(services.needsSignInAgain(for: gated))
        XCTAssertNil(services.downloadFailure(for: gated))
    }

    func testAnInstalledModelLosesItsSignInPrompt() async throws {
        let (fixture, gated) = try gatedFixture()
        StubProtocol.reset { _ in .body(status: 401, data: Data()) }
        let services = makeServices(fixture, account: try await signedInAccount())
        try services.download(gated)
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        try install(gated.id, in: fixture)
        services.refreshInstalled()
        XCTAssertFalse(services.needsSignInAgain(for: gated))
    }

    /// A 401 to the token a download read before a new Save is about the old token: no sign-in prompt.
    func testARefusalOfAnOlderTokenAsksNothing() async throws {
        let (fixture, gated) = try gatedFixture()
        // The stub holds its lock while it asks for a reply: signal from inside instead of polling its requests.
        let asked = DispatchSemaphore(value: 0), answer = DispatchSemaphore(value: 0)
        StubProtocol.reset { _ in
            asked.signal()
            answer.wait()
            return .body(status: 401, data: Data())
        }
        let account = try await signedInAccount()
        let services = makeServices(fixture, account: account)
        try services.download(gated)
        while asked.wait(timeout: .now()) == .timedOut { try await Task.sleep(for: .milliseconds(1)) }
        let newer = "hf_" + String(repeating: "Nw6", count: 9) // secret-scan:allow
        _ = await account.save(newer)
        answer.signal()
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertFalse(services.needsSignInAgain(for: gated))
        XCTAssertNotEqual(services.downloadFailure(for: gated), StudioState.message(for: DownloadError.needsSignIn))
        XCTAssertEqual(account.status, .signedIn(name: nil))
    }

    /// A Save that finishes while the download waits for the account to load is the token it then sends: a 401 to
    /// that token asks to sign in again.
    func testASaveBeforeTheTokenIsReadStillAsksToSignIn() async throws {
        let (fixture, gated) = try gatedFixture()
        StubProtocol.reset { _ in .body(status: 401, data: Data()) }
        let store = BlockingSaveTokenStore()
        let account = HuggingFaceAccount(store: store) { _ in .unreachable }
        let services = makeServices(fixture, account: account)
        XCTAssertEqual(account.status, .unknown)
        let saving = Task { await account.save(Self.accountToken) }
        while store.saveStarted.wait(timeout: .now()) == .timedOut { try await Task.sleep(for: .milliseconds(1)) }
        try services.download(gated)
        // The download's refresh is queued behind the blocked Save: two store calls asked for and not finished.
        try await waitFor({ account.pendingStoreCalls == 2 }, timeout: .seconds(5))
        store.finishSave.signal()
        _ = await saving.value
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertTrue(services.needsSignInAgain(for: gated))
        XCTAssertEqual(services.downloadFailure(for: gated), StudioState.message(for: DownloadError.needsSignIn))
    }

    /// A Save that failed in the Keychain left the old token stored: a 401 to it still asks to sign in again.
    func testAFailedSaveDoesNotHideARefusalOfTheStoredToken() async throws {
        let (fixture, gated) = try gatedFixture()
        let asked = DispatchSemaphore(value: 0), answer = DispatchSemaphore(value: 0)
        StubProtocol.reset { _ in
            asked.signal()
            answer.wait()
            return .body(status: 401, data: Data())
        }
        let store = ThreadRecordingTokenStore()
        let account = HuggingFaceAccount(store: store) { _ in .unreachable }
        _ = await account.save(Self.accountToken)
        let services = makeServices(fixture, account: account)
        try services.download(gated)
        while asked.wait(timeout: .now()) == .timedOut { try await Task.sleep(for: .milliseconds(1)) }
        store.failWrites = true
        let message = await account.save("hf_" + String(repeating: "Fa1", count: 9)) // secret-scan:allow
        XCTAssertEqual(message, HuggingFaceAccount.keychainMessage)
        answer.signal()
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertTrue(services.needsSignInAgain(for: gated))
        XCTAssertEqual(services.downloadFailure(for: gated), StudioState.message(for: DownloadError.needsSignIn))
    }

    /// No token could be read for the download, and a Save came while it ran: the refusal asks nothing.
    func testARefusalWithoutATokenAfterASaveAsksNothing() async throws {
        let (fixture, gated) = try gatedFixture()
        let asked = DispatchSemaphore(value: 0), answer = DispatchSemaphore(value: 0)
        StubProtocol.reset { _ in
            asked.signal()
            answer.wait()
            return .body(status: 401, data: Data())
        }
        let store = InMemoryTokenStore()
        try store.save(try HuggingFaceToken(validating: Self.accountToken))
        let account = HuggingFaceAccount(store: store) { _ in .unreachable }
        await account.refresh()
        let services = makeServices(fixture, account: account)
        try store.delete()
        try services.download(gated)
        while asked.wait(timeout: .now()) == .timedOut { try await Task.sleep(for: .milliseconds(1)) }
        _ = await account.save("hf_" + String(repeating: "Ns5", count: 9)) // secret-scan:allow
        answer.signal()
        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        XCTAssertFalse(services.needsSignInAgain(for: gated))
        XCTAssertNotEqual(services.downloadFailure(for: gated), StudioState.message(for: DownloadError.needsSignIn))
    }

    /// A Save stuck in the Keychain doesn't hold up recording a refusal.
    func testABlockedSaveDoesNotDelayARefusal() async throws {
        let (fixture, gated) = try gatedFixture()
        let asked = DispatchSemaphore(value: 0), answer = DispatchSemaphore(value: 0)
        StubProtocol.reset { _ in
            asked.signal()
            answer.wait()
            return .body(status: 401, data: Data())
        }
        let store = BlockingSaveTokenStore()
        try store.inner.save(try HuggingFaceToken(validating: Self.accountToken))
        let account = HuggingFaceAccount(store: store) { _ in .unreachable }
        await account.refresh()
        let services = makeServices(fixture, account: account)
        try services.download(gated)
        while asked.wait(timeout: .now()) == .timedOut { try await Task.sleep(for: .milliseconds(1)) }
        let saving = Task { await account.save("hf_" + String(repeating: "Bk4", count: 9)) } // secret-scan:allow
        while store.saveStarted.wait(timeout: .now()) == .timedOut { try await Task.sleep(for: .milliseconds(1)) }
        answer.signal()
        do {
            try await waitFor({ services.downloadFailure(for: gated) != nil }, timeout: .seconds(1))
        } catch {
            XCTFail("the refusal waited for the blocked Save")
        }
        store.finishSave.signal()
        _ = await saving.value
    }
}
