import Foundation
import XCTest
@testable import ImagenCore

final class ModelDownloaderTests: XCTestCase {
    typealias Fixture = DownloadFixtures

    let rev40 = Fixture.rev40
    let weights = Fixture.bytes(300)
    let config = Fixture.bytes(20, seed: 9)

    var fixtureComponent: ModelComponent {
        Fixture.component("transformer", installPath: "org/model-bf16", files: [
            Fixture.file("transformer/w.safetensors", content: weights),
            Fixture.file("vae/config.json", content: config, installName: "config.json"),
        ])
    }

    var catalog: ModelCatalog {
        get throws {
            try ModelCatalog(components: [fixtureComponent], variants: [Fixture.variant("v", components: ["transformer"])])
        }
    }

    var variant: ModelVariant { get throws { try XCTUnwrap(catalog.variant(id: "v")) } }

    var store: ModelStore!

    override func setUpWithError() throws {
        store = ModelStore(root: try Fixture.temporaryRoot(self))
        StubProtocol.reset { [weights, config] request in
            Self.serve(request, files: ["transformer/w.safetensors": weights, "vae/config.json": config])
        }
    }

    /// Serves each file from its pinned URL, honouring `Range`.
    static func serve(_ request: URLRequest, files: [String: Data]) -> StubProtocol.Reply {
        let path = request.url?.path ?? ""
        guard let (_, data) = files.first(where: { path.hasSuffix("/resolve/\(Fixture.rev40)/\($0.key)") }) else {
            return .body(status: 404, data: Data())
        }
        if let range = request.value(forHTTPHeaderField: "Range"), range.hasPrefix("bytes="),
           let start = Int(range.dropFirst(6).dropLast()) {
            return .body(status: 206, headers: ["Content-Range": "bytes \(start)-\(data.count - 1)/\(data.count)"],
                         data: data.subdata(in: start..<data.count))
        }
        return .body(status: 200, data: data)
    }

    func downloader(diskSpace: @escaping @Sendable (URL) -> Int64 = { _ in 1 << 50 }) -> ModelDownloader {
        ModelDownloader(store: store, session: StubProtocol.session(), diskSpace: diskSpace)
    }

    func download(_ downloader: ModelDownloader? = nil) async throws {
        try await (downloader ?? self.downloader()).download(try variant, catalog: try catalog) { _ in }
    }

    func assertDownloadFails(_ expected: DownloadError, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await download()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? DownloadError, expected, file: file, line: line)
        }
    }

    var dir: URL { store.directory(for: fixtureComponent) }
    var marker: URL { dir.appendingPathComponent(".imagen-complete") }
    var weightsURL: URL { dir.appendingPathComponent("transformer/w.safetensors") }
    var partialURL: URL { dir.appendingPathComponent("transformer/w.safetensors.partial") }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: - URL

    func testURLIsPinnedToRevision() throws {
        let url = try ModelDownloader.url(for: fixtureComponent, file: fixtureComponent.files[0])
        XCTAssertEqual(url.absoluteString, "https://huggingface.co/org/repo/resolve/\(rev40)/transformer/w.safetensors")
    }

    // MARK: - Verify and install

    func testDownloadVerifiesAndInstalls() async throws {
        let fractions = FractionLog()
        try await downloader().download(try variant, catalog: try catalog) { fractions.append($0) }
        XCTAssertTrue(store.isInstalled(fixtureComponent))
        XCTAssertTrue(store.isInstalled(try variant, in: try catalog))
        XCTAssertEqual(try Data(contentsOf: weightsURL), weights)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("config.json")), config)
        let written = try JSONDecoder().decode(ModelStore.Marker.self, from: Data(contentsOf: marker))
        XCTAssertEqual(written.revision, rev40)
        XCTAssertEqual(written.files["transformer/w.safetensors"], ModelStore.stamp(at: weightsURL),
                       "the marker stamps each verified file's size and date")
        XCTAssertEqual(written.files.count, 2)
        XCTAssertFalse(exists(partialURL))
        XCTAssertEqual(fractions.values.last, 1.0)
        XCTAssertEqual(fractions.values, fractions.values.sorted(), "progress never goes back")
    }

    func testInstalledVariantIsNotDownloadedAgain() async throws {
        try await download()
        StubProtocol.reset { _ in .body(status: 500, data: Data()) }
        try await download()
        XCTAssertTrue(StubProtocol.requests.isEmpty)
    }

    func testHashMismatchDeletesAndThrows() async {
        StubProtocol.reset { [weights, config] request in
            var tampered = weights
            tampered[5] ^= 0xFF
            return Self.serve(request, files: ["transformer/w.safetensors": tampered, "vae/config.json": config])
        }
        await assertDownloadFails(.hashMismatch(file: "transformer/w.safetensors"))
        XCTAssertFalse(exists(weightsURL))
        XCTAssertFalse(exists(partialURL))
        XCTAssertFalse(exists(marker))
        XCTAssertFalse(store.isInstalled(fixtureComponent))
    }

    func testOversizedResponseIsAHashMismatch() async {
        StubProtocol.reset { [weights, config] request in
            Self.serve(request, files: ["transformer/w.safetensors": weights + Data([1, 2, 3]), "vae/config.json": config])
        }
        await assertDownloadFails(.hashMismatch(file: "transformer/w.safetensors"))
        XCTAssertFalse(exists(partialURL))
    }

    func testBadStatusThrows() async {
        StubProtocol.reset { _ in .body(status: 404, data: Data("not found".utf8)) }
        await assertDownloadFails(.badStatus(404))
        XCTAssertFalse(exists(marker))
    }

    // MARK: - Resume

    func testResumeSendsRangeHeader() async throws {
        try FileManager.default.createDirectory(at: partialURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try weights.prefix(10).write(to: partialURL)
        try await download()
        let ranges = StubProtocol.requests.filter { $0.url.path.hasSuffix("w.safetensors") }.map { $0.headers["Range"] }
        XCTAssertEqual(ranges, ["bytes=10-"])
        XCTAssertEqual(try Data(contentsOf: weightsURL), weights)
        XCTAssertTrue(store.isInstalled(fixtureComponent))
    }

    func testServerIgnoringRangeRestartsTheFile() async throws {
        try FileManager.default.createDirectory(at: partialURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xEE, count: 10).write(to: partialURL)
        StubProtocol.reset { [weights, config] request in
            var plain = request
            plain.setValue(nil, forHTTPHeaderField: "Range")
            return Self.serve(plain, files: ["transformer/w.safetensors": weights, "vae/config.json": config])
        }
        try await download()
        XCTAssertEqual(try Data(contentsOf: weightsURL), weights)
        XCTAssertTrue(store.isInstalled(fixtureComponent))
    }

    func testCancellationKeepsThePartial() async throws {
        StubProtocol.reset { [weights] _ in .stall(status: 200, data: weights.prefix(100)) }
        let downloader = downloader()
        let variant = try variant
        let catalog = try catalog
        let task = Task { try await downloader.download(variant, catalog: catalog) { _ in } }
        let deadline = Date().addingTimeInterval(5)
        while (try? FileManager.default.attributesOfItem(atPath: partialURL.path)[.size] as? Int) ?? 0 < 100,
              Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        task.cancel()
        do {
            try await task.value
            XCTFail("expected .cancelled")
        } catch {
            XCTAssertEqual(error as? DownloadError, .cancelled)
        }
        XCTAssertEqual(try Data(contentsOf: partialURL), weights.prefix(100))
        XCTAssertFalse(exists(marker))
    }

    // MARK: - Disk space

    func testNotEnoughDiskFailsBeforeAnyRequest() async {
        do {
            try await download(downloader { _ in 1 })
            XCTFail("expected .notEnoughDisk")
        } catch {
            let needed = Int64(weights.count + config.count) + (1 << 30)
            XCTAssertEqual(error as? DownloadError, .notEnoughDisk(needed: needed, available: 1))
        }
        XCTAssertTrue(StubProtocol.requests.isEmpty)
        XCTAssertFalse(exists(dir))
    }

    /// The transport reports the full disk (the session's own write failed).
    func testDiskFullMidDownloadCleansUp() async {
        let outOfSpace = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        StubProtocol.reset { [weights] _ in .failAfter(status: 200, data: weights.prefix(50), error: outOfSpace) }
        await assertDownloadFails(.notEnoughDisk(needed: Int64(weights.count) + (1 << 30), available: 1 << 50))
        XCTAssertFalse(exists(marker))
        XCTAssertFalse(exists(partialURL), "a full disk frees the partial")
        XCTAssertFalse(store.isInstalled(fixtureComponent))
    }

    /// Writing a chunk to the partial file fails with ENOSPC.
    func testDiskFullOnWriteFreesThePartial() async throws {
        let downloader = ModelDownloader(store: store, session: StubProtocol.session(), diskSpace: { _ in 1 << 50 },
                                         writeChunk: { _, _ in throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)) })
        do {
            try await downloader.download(try variant, catalog: try catalog) { _ in }
            XCTFail("expected .notEnoughDisk")
        } catch {
            XCTAssertEqual(error as? DownloadError, .notEnoughDisk(needed: Int64(weights.count) + (1 << 30), available: 1 << 50))
        }
        XCTAssertFalse(exists(partialURL))
        XCTAssertFalse(exists(marker))
    }

    // MARK: - Hosts and headers

    func testRedirectToOtherHostRefused() async {
        StubProtocol.reset { request in
            request.url?.host == "evil.example" ? .body(status: 200, data: Data("evil".utf8)) : .redirect("https://evil.example/w")
        }
        await assertDownloadFails(.disallowedHost)
        XCTAssertFalse(StubProtocol.requests.contains { $0.url.host == "evil.example" })
        XCTAssertFalse(exists(marker))
    }

    func testRedirectToPlainHTTPRefused() async {
        StubProtocol.reset { _ in .redirect("http://cdn-lfs.hf.co/w") }
        await assertDownloadFails(.disallowedHost)
    }

    func testRedirectToLookalikeHostRefused() async {
        StubProtocol.reset { _ in .redirect("https://evilhf.co/w") }
        await assertDownloadFails(.disallowedHost)
    }

    func testRedirectToHuggingFaceCDNIsFollowed() async throws {
        StubProtocol.reset { [weights, config] request in
            if request.url?.host == "huggingface.co" {
                return .redirect("https://us.aws.cdn.hf.co\(request.url!.path)")
            }
            return Self.serve(request, files: ["transformer/w.safetensors": weights, "vae/config.json": config])
        }
        try await download()
        XCTAssertTrue(store.isInstalled(fixtureComponent))
        XCTAssertTrue(StubProtocol.requests.contains { $0.url.host == "us.aws.cdn.hf.co" })
    }

    func testIsAllowedHost() {
        let allowed = ["https://huggingface.co/x", "https://cdn-lfs.huggingface.co/x", "https://cas-bridge.xethub.hf.co/x",
                       "https://us.aws.cdn.hf.co/x"]
        let refused = ["http://huggingface.co/x", "https://hf.co.evil.example/x", "https://evilhuggingface.co/x",
                       "https://evilhf.co/x", "https://example.com/x", "ftp://huggingface.co/x"]
        for url in allowed { XCTAssertTrue(ModelDownloader.isAllowed(URL(string: url)!), url) }
        for url in refused { XCTAssertFalse(ModelDownloader.isAllowed(URL(string: url)!), url) }
    }

    func testNoAuthorizationHeaderSent() async throws {
        StubProtocol.reset { [weights, config] request in
            if request.url?.host == "huggingface.co" {
                return .redirect("https://cas-bridge.xethub.hf.co\(request.url!.path)")
            }
            return Self.serve(request, files: ["transformer/w.safetensors": weights, "vae/config.json": config])
        }
        try await download()
        XCTAssertFalse(StubProtocol.requests.isEmpty)
        for request in StubProtocol.requests {
            XCTAssertNil(request.headers.first { $0.key.lowercased() == "authorization" }, request.url.absoluteString)
            XCTAssertNil(request.headers.first { $0.key.lowercased() == "cookie" }, request.url.absoluteString)
        }
    }
}

extension ModelDownloaderTests {
    // MARK: - Files in place without a marker

    func placeFinalFiles(weights placed: Data) throws {
        try FileManager.default.createDirectory(at: weightsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try placed.write(to: weightsURL)
        try config.write(to: dir.appendingPathComponent("config.json"))
    }

    func testTamperedFinalFileWithoutMarkerIsDownloadedAgain() async throws {
        var tampered = weights
        tampered[0] ^= 0xFF
        try placeFinalFiles(weights: tampered)
        try await download()
        XCTAssertEqual(try Data(contentsOf: weightsURL), weights)
        XCTAssertEqual(StubProtocol.requests.map(\.url.lastPathComponent), ["w.safetensors"])
        XCTAssertTrue(store.isInstalled(fixtureComponent))
    }

    func testVerifiedFinalFileWithoutMarkerIsKeptWithoutARequest() async throws {
        try placeFinalFiles(weights: weights)
        try await download()
        XCTAssertTrue(StubProtocol.requests.isEmpty)
        XCTAssertTrue(store.isInstalled(fixtureComponent))
    }

    // MARK: - Concurrent downloads

    func testOverlappingDownloadsOfSharedComponentInstallCorrectBytes() async throws {
        let encoderA = Fixture.bytes(30, seed: 1)
        let encoderB = Fixture.bytes(30, seed: 2)
        let shared = fixtureComponent
        let catalog = try ModelCatalog(components: [
            shared,
            Fixture.component("enc-a", installPath: "enc/a", files: [Fixture.file("a.safetensors", content: encoderA)]),
            Fixture.component("enc-b", installPath: "enc/b", files: [Fixture.file("b.safetensors", content: encoderB)]),
        ], variants: [
            Fixture.variant("va", components: ["transformer", "enc-a"]),
            Fixture.variant("vb", components: ["transformer", "enc-b"]),
        ])
        let files = ["transformer/w.safetensors": weights, "vae/config.json": config,
                     "a.safetensors": encoderA, "b.safetensors": encoderB]
        StubProtocol.reset { request in
            guard case let .body(200, _, data) = Self.serve(request, files: files) else { return Self.serve(request, files: files) }
            return .slow(data: data, seconds: 0.2)
        }
        let downloader = downloader()
        let first = try XCTUnwrap(catalog.variant(id: "va"))
        let second = try XCTUnwrap(catalog.variant(id: "vb"))
        async let downloadA: Void = downloader.download(first, catalog: catalog) { _ in }
        async let downloadB: Void = downloader.download(second, catalog: catalog) { _ in }
        _ = try await (downloadA, downloadB)

        let sharedRequests = StubProtocol.requests.filter { $0.url.lastPathComponent == "w.safetensors" }
        XCTAssertEqual(sharedRequests.count, 1, "the shared file is fetched once")
        XCTAssertEqual(Fixture.sha256Hex(try Data(contentsOf: weightsURL)), shared.files[0].sha256)
        XCTAssertTrue(store.isInstalled(first, in: catalog))
        XCTAssertTrue(store.isInstalled(second, in: catalog))
    }

    func testNetworkErrorKeepsThePartialForResume() async {
        StubProtocol.reset { [weights] _ in .failAfter(status: 200, data: weights.prefix(50), error: URLError(.networkConnectionLost)) }
        do {
            try await download()
            XCTFail("expected an error")
        } catch {
            guard case .network = error as? DownloadError else { return XCTFail("got \(error)") }
        }
        XCTAssertEqual(try? Data(contentsOf: partialURL), weights.prefix(50))
        XCTAssertFalse(exists(marker))
    }
}

/// Collects progress fractions from any thread.
final class FractionLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []

    func append(_ value: Double) {
        lock.lock()
        stored.append(value)
        lock.unlock()
    }

    var values: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
