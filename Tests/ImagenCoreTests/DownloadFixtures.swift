import CryptoKit
import Foundation
import XCTest
@testable import ImagenCore

/// Small, fully valid catalogs and a temporary models root for the store and downloader tests.
enum DownloadFixtures {
    static let rev40 = "0123456789abcdef0123456789abcdef01234567"

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func file(_ path: String, content: Data, installName: String? = nil) -> ModelFile {
        ModelFile(path: path, size: Int64(content.count), sha256: sha256Hex(content), installName: installName)
    }

    static func component(_ id: String, repo: String = "org/repo", installPath: String,
                          files: [ModelFile]) -> ModelComponent {
        ModelComponent(id: id, role: .transformer, repo: repo, revision: rev40, installPath: installPath, files: files)
    }

    static func variant(_ id: String, components: [String]) -> ModelVariant {
        ModelVariant(id: id, displayName: id, quantization: .q4, licence: "Apache-2.0",
                     licenceURL: URL(string: "https://example.com/LICENSE")!, componentIDs: components,
                     peaks: [PeakMemory(kind: .create, side: 512, bytes: 1000)], defaultSteps: 4,
                     tasks: ImageTask.flux)
    }

    /// Deterministic bytes of the given length.
    static func bytes(_ count: Int, seed: UInt8 = 7) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) })
    }

    /// A unique, empty temporary folder, removed when the test ends.
    static func temporaryRoot(_ testCase: XCTestCase) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("imagen-models-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Puts a component on disk as an installed one: every file at its install path plus the marker, stamped as
    /// verified unless `marker` gives the marker's text (an earlier version's marker is the bare revision).
    static func install(_ component: ModelComponent, contents: [Data], in store: ModelStore,
                        marker: String? = nil) throws {
        let dir = store.directory(for: component)
        for (file, data) in zip(component.files, contents) {
            let url = dir.appendingPathComponent(file.installRelativePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        if let marker {
            try Data(marker.utf8).write(to: dir.appendingPathComponent(".imagen-complete"))
        } else {
            try store.writeVerifiedMarker(for: component)
        }
    }
}

extension ImageTask {
    /// The tasks a FLUX variant does: every one but Upscale.
    static let flux = Set(allCases.filter { $0.engine == .flux2 })
}

extension AppFeature {
    /// The features FLUX models do: every one but Upscale, in the app's order.
    static let flux = allCases.filter { $0.task.engine == .flux2 && $0 != .adult }
}

/// Serves canned replies to every request of a session built with `StubProtocol.session()`. No real network.
final class StubProtocol: URLProtocol {
    enum Reply {
        /// A complete response, delivered in a few chunks.
        case body(status: Int, headers: [String: String] = [:], data: Data)
        /// A redirect to another absolute URL.
        case redirect(String)
        /// Sends the headers and `data`, then fails with `error`.
        case failAfter(status: Int, data: Data, error: Error)
        /// Sends the headers and `data`, then never finishes (until the task is cancelled).
        case stall(status: Int, data: Data)
        /// A complete 200 response that finishes only after `seconds`, so concurrent downloads overlap.
        case slow(data: Data, seconds: TimeInterval)
    }

    struct Recorded {
        let url: URL
        let headers: [String: String]
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (URLRequest) -> Reply = { _ in .body(status: 404, data: Data()) }
    nonisolated(unsafe) private static var recorded: [Recorded] = []

    static func reset(_ newHandler: @escaping (URLRequest) -> Reply) {
        lock.lock()
        defer { lock.unlock() }
        handler = newHandler
        recorded = []
    }

    static var requests: [Recorded] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: config)
    }

    // swiftlint:disable:next static_over_final_class
    override class func canInit(with request: URLRequest) -> Bool { true }
    // swiftlint:disable:next static_over_final_class
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        Self.lock.lock()
        Self.recorded.append(Recorded(url: url, headers: request.allHTTPHeaderFields ?? [:]))
        let reply = Self.handler(request)
        Self.lock.unlock()

        switch reply {
        case let .body(status, headers, data):
            send(status: status, headers: headers, url: url, client: client)
            deliver(data, to: client)
            client.urlProtocolDidFinishLoading(self)
        case let .redirect(location):
            let target = URL(string: location)!
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": location])!
            var next = URLRequest(url: target)
            next.allHTTPHeaderFields = request.allHTTPHeaderFields
            client.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        case let .failAfter(status, data, error):
            send(status: status, headers: [:], url: url, client: client)
            deliver(data, to: client)
            // Fail a moment later, as a dropped connection does; the session drops bytes followed at once by an error.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { [self] in
                client.urlProtocol(self, didFailWithError: error)
            }
        case let .stall(status, data):
            send(status: status, headers: [:], url: url, client: client)
            deliver(data, to: client)
        case let .slow(data, seconds):
            send(status: 200, headers: [:], url: url, client: client)
            deliver(data, to: client)
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in
                client.urlProtocolDidFinishLoading(self)
            }
        }
    }

    override func stopLoading() {}

    private func send(status: Int, headers: [String: String], url: URL, client: URLProtocolClient) {
        // A content type, as Hugging Face sends, so the session delivers bytes without waiting to sniff them.
        let fields = headers.merging(["Content-Type": "application/octet-stream"]) { given, _ in given }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }

    private func deliver(_ data: Data, to client: URLProtocolClient) {
        let chunk = max(1, data.count / 3)
        var start = data.startIndex
        while start < data.endIndex {
            let end = min(start + chunk, data.endIndex)
            client.urlProtocol(self, didLoad: data[start..<end])
            start = end
        }
    }
}
