import Foundation
import XCTest
@testable import ImagenCore

/// Gated models: the user's token goes only to `huggingface.co` itself, and only for a model marked `needsAccount`.
extension ModelDownloaderTests {
    static let fakeToken = "hf_" + String(repeating: "Tk5", count: 9) // secret-scan:allow

    var gatedCatalog: ModelCatalog {
        get throws {
            var gated = Fixture.variant("gated", components: ["transformer"])
            gated.needsAccount = true
            return try ModelCatalog(components: [fixtureComponent],
                                    variants: [Fixture.variant("v", components: ["transformer"]), gated])
        }
    }

    func downloadWithToken(_ id: String, token: String?) async throws {
        let catalog = try gatedCatalog
        let downloader = ModelDownloader(store: store, session: StubProtocol.session(), token: { token },
                                         diskSpace: { _ in 1 << 50 })
        try await downloader.download(try XCTUnwrap(catalog.variant(id: id)), catalog: catalog) { _ in }
    }

    func authorization(_ request: StubProtocol.Recorded) -> String? {
        request.headers.first { $0.key.lowercased() == "authorization" }?.value
    }

    func testAGatedModelSendsTheTokenToHuggingFace() async throws {
        try await downloadWithToken("gated", token: Self.fakeToken)
        XCTAssertTrue(store.isInstalled(fixtureComponent))
        XCTAssertEqual(StubProtocol.requests.count, 2)
        for request in StubProtocol.requests {
            XCTAssertEqual(request.url.host, "huggingface.co")
            XCTAssertEqual(authorization(request), "Bearer \(Self.fakeToken)")
        }
    }

    func testAModelWithoutTheMarkNeverSendsTheToken() async throws {
        try await downloadWithToken("v", token: Self.fakeToken)
        XCTAssertTrue(store.isInstalled(fixtureComponent))
        XCTAssertFalse(StubProtocol.requests.isEmpty)
        for request in StubProtocol.requests { XCTAssertNil(authorization(request), request.url.absoluteString) }
    }

    func testTheTokenIsNotSentOnToTheFileCDN() async throws {
        StubProtocol.reset { [weights, config] request in
            if request.url?.host == "huggingface.co" { return .redirect("https://cdn.hf.co\(request.url!.path)") }
            return Self.serve(request, files: ["transformer/w.safetensors": weights, "vae/config.json": config])
        }
        try await downloadWithToken("gated", token: Self.fakeToken)
        XCTAssertTrue(store.isInstalled(fixtureComponent))
        let cdn = StubProtocol.requests.filter { $0.url.host == "cdn.hf.co" }
        XCTAssertEqual(cdn.count, 2)
        for request in cdn {
            XCTAssertNil(authorization(request), request.url.absoluteString)
            XCTAssertNil(request.headers.first { $0.key.lowercased() == "cookie" })
        }
        XCTAssertTrue(StubProtocol.requests.filter { $0.url.host == "huggingface.co" }
            .allSatisfy { authorization($0) == "Bearer \(Self.fakeToken)" })
    }

    /// Signed in, but the token couldn't be read when the download started: a refusal says to sign in again, not to
    /// accept terms that may already be accepted.
    func testAGatedModelWithoutAReadableTokenSendsNoneAndAsksToSignInAgain() async throws {
        for status in [401, 403] {
            StubProtocol.reset { _ in .body(status: status, data: Data("Access to model is restricted".utf8)) }
            do {
                try await downloadWithToken("gated", token: nil)
                XCTFail("expected needsSignIn")
            } catch {
                XCTAssertEqual(error as? DownloadError, .needsSignIn)
            }
            XCTAssertNil(StubProtocol.requests.compactMap(authorization).first)
        }
    }

    func testARefusalFromTheFileCDNStaysABadStatus() async throws {
        StubProtocol.reset { request in
            request.url?.host == "huggingface.co" ? .redirect("https://cdn.hf.co\(request.url!.path)")
                : .body(status: 403, data: Data())
        }
        do {
            try await downloadWithToken("gated", token: Self.fakeToken)
            XCTFail("expected badStatus")
        } catch {
            XCTAssertEqual(error as? DownloadError, .badStatus(403))
        }
    }

    @MainActor func testTheSignInAgainMessage() {
        XCTAssertEqual(StudioState.message(for: DownloadError.needsSignIn),
                       "Hugging Face didn't accept your token, or imagen couldn't read it. Sign in again in Settings → General.")
    }

    func testTheDefaultSessionKeepsNothing() {
        let config = ModelDownloader.makeSession().configuration
        XCTAssertNil(config.urlCache)
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
    }

    @MainActor func testARefusalWithATokenNeedsAccessAndNeverCarriesIt() async throws {
        StubProtocol.reset { _ in .body(status: 403, data: Data()) }
        do {
            try await downloadWithToken("gated", token: Self.fakeToken)
            XCTFail("expected needsAccess")
        } catch {
            XCTAssertEqual(error as? DownloadError, .needsAccess(repo: "org/repo"))
            XCTAssertFalse(String(describing: error).contains("Tk5"))
            XCTAssertFalse(StudioState.message(for: error as! DownloadError).contains("Tk5")) // swiftlint:disable:this force_cast
        }
    }

    func testAnUngatedRefusalStaysABadStatus() async throws {
        StubProtocol.reset { _ in .body(status: 401, data: Data()) }
        do {
            try await downloadWithToken("v", token: Self.fakeToken)
            XCTFail("expected badStatus")
        } catch {
            XCTAssertEqual(error as? DownloadError, .badStatus(401))
        }
    }

    @MainActor func testTheNeedsAccessMessageAndModelPage() {
        XCTAssertEqual(StudioState.message(for: DownloadError.needsAccess(repo: "org/repo")),
                       "This model needs you to accept its terms on Hugging Face. Open the model page, accept, then "
                           + "try again.")
        XCTAssertEqual(ModelDownloader.modelPage(repo: "org/repo")?.absoluteString, "https://huggingface.co/org/repo")
        for bad in ["org", "org/repo/x", "../x", "org/..", "/repo", "org/re po", "org/repo?x=1", "org/repo#x"] {
            XCTAssertNil(ModelDownloader.modelPage(repo: bad), bad)
        }
    }

    /// Serves files under `/api/resolve-cache…`, and redirects every other request there, on huggingface.co itself.
    func redirectWithinHuggingFace() {
        StubProtocol.reset { [weights, config] request in
            let path = request.url!.path
            if path.hasPrefix("/api/resolve-cache") {
                return Self.serve(request, files: ["transformer/w.safetensors": weights, "vae/config.json": config])
            }
            return .redirect("https://huggingface.co/api/resolve-cache\(path)")
        }
    }

    func testARedirectWithinHuggingFaceKeepsTheToken() async throws {
        redirectWithinHuggingFace()
        try await downloadWithToken("gated", token: Self.fakeToken)
        XCTAssertTrue(store.isInstalled(fixtureComponent))
        let redirected = StubProtocol.requests.filter { $0.url.path.hasPrefix("/api/resolve-cache") }
        XCTAssertEqual(redirected.count, 2)
        for request in redirected { XCTAssertEqual(authorization(request), "Bearer \(Self.fakeToken)") }
    }

    func testARedirectWithinHuggingFaceOfAnUngatedModelCarriesNoToken() async throws {
        redirectWithinHuggingFace()
        try await downloadWithToken("v", token: Self.fakeToken)
        XCTAssertTrue(store.isInstalled(fixtureComponent))
        XCTAssertEqual(StubProtocol.requests.count, 4)
        for request in StubProtocol.requests { XCTAssertNil(authorization(request), request.url.absoluteString) }
    }

    func testARedirectToALookalikeOrPlainHTTPHostNeverGetsTheToken() {
        XCTAssertTrue(ModelDownloader.mayCarryToken(URL(string: "https://huggingface.co/api/resolve-cache/x")!))
        for url in ["https://cdn.hf.co/x", "https://cdn-lfs.huggingface.co/x", "http://huggingface.co/x",
                    "https://huggingface.co.evil.example/x", "https://huggingface.co:8443/x"] {
            XCTAssertFalse(ModelDownloader.mayCarryToken(URL(string: url)!), url)
        }
    }

    func testARejectedTokenAsksToSignInAgainAndMissingTermsAskToAccept() async throws {
        StubProtocol.reset { _ in .body(status: 401, data: Data()) }
        do {
            try await downloadWithToken("gated", token: Self.fakeToken)
            XCTFail("expected needsSignIn")
        } catch {
            XCTAssertEqual(error as? DownloadError, .needsSignIn, "401 with a token: Hugging Face didn't accept it")
        }
        StubProtocol.reset { _ in .body(status: 403, data: Data()) }
        do {
            try await downloadWithToken("gated", token: Self.fakeToken)
            XCTFail("expected needsAccess")
        } catch {
            XCTAssertEqual(error as? DownloadError, .needsAccess(repo: "org/repo"), "403 with a token: terms not accepted")
        }
    }
}
