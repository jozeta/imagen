import Foundation
import XCTest
@testable import ImagenCore

/// Checking a token with `https://huggingface.co/api/whoami-v2`, served by `StubProtocol` (no real network).
final class HuggingFaceWhoAmITests: XCTestCase {
    var token: HuggingFaceToken!

    override func setUpWithError() throws {
        token = try HuggingFaceToken(validating: "hf_" + String(repeating: "Qq7", count: 8)) // secret-scan:allow
    }

    func check() async -> HuggingFaceWhoAmI.Result {
        await HuggingFaceWhoAmI.check(token, session: StubProtocol.session())
    }

    func testAnAcceptedTokenGivesTheAccountName() async throws {
        StubProtocol.reset { _ in .body(status: 200, data: Data(#"{"type":"user","name":"some-user","orgs":[]}"#.utf8)) }
        let result = await check()
        XCTAssertEqual(result, .accepted(name: "some-user"))
        let request = try XCTUnwrap(StubProtocol.requests.first)
        XCTAssertEqual(StubProtocol.requests.count, 1)
        XCTAssertEqual(request.url.absoluteString, "https://huggingface.co/api/whoami-v2")
        XCTAssertEqual(request.headers["Authorization"], "Bearer \(token.value)")
        XCTAssertNil(request.headers.first { $0.key.lowercased() == "cookie" })
    }

    func testALongNameIsCutTo100Characters() async {
        let long = String(repeating: "n", count: 300)
        StubProtocol.reset { _ in .body(status: 200, data: Data(#"{"name":"\#(long)"}"#.utf8)) }
        let result = await check()
        XCTAssertEqual(result, .accepted(name: String(repeating: "n", count: 100)))
    }

    func testAMissingOrOddNameStillSignsIn() async {
        for body in [#"{"type":"user"}"#, #"{"name":42}"#, #"{"name":"  "}"#, "not json", #"["x"]"#] {
            StubProtocol.reset { _ in .body(status: 200, data: Data(body.utf8)) }
            let result = await check()
            XCTAssertEqual(result, .accepted(name: nil), body)
        }
    }

    func testControlCharactersAreDroppedFromTheName() {
        XCTAssertEqual(HuggingFaceWhoAmI.name(from: Data(#"{"name":"a\nb\u0007c"}"#.utf8)), "abc")
    }

    func testA401IsARejection() async {
        StubProtocol.reset { _ in .body(status: 401, data: Data(#"{"error":"Invalid credentials"}"#.utf8)) }
        let result = await check()
        XCTAssertEqual(result, .rejected)
    }

    func testOtherAnswersAndNetworkFailuresAreUnreachable() async {
        StubProtocol.reset { _ in .body(status: 503, data: Data()) }
        var result = await check()
        XCTAssertEqual(result, .unreachable)
        StubProtocol.reset { _ in .failAfter(status: 200, data: Data(), error: URLError(.notConnectedToInternet)) }
        result = await check()
        XCTAssertEqual(result, .unreachable)
    }

    func testARedirectIsNotFollowed() async {
        StubProtocol.reset { request in
            request.url?.host == "huggingface.co" ? .redirect("https://elsewhere.example/api/whoami-v2")
                : .body(status: 200, data: Data(#"{"name":"elsewhere"}"#.utf8))
        }
        let result = await check()
        XCTAssertEqual(result, .unreachable)
        XCTAssertEqual(StubProtocol.requests.map { $0.url.host }, ["huggingface.co"])
    }
}
