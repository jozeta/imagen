import Foundation
import XCTest
@testable import ImagenCore

/// A caller that waits for a download another caller runs: it can be cancelled, and it sees the progress.
extension ModelDownloaderTests {
    /// Every file arrives straight away but its response ends half a second later, so a second caller joins mid-download.
    func serveSlowly() {
        StubProtocol.reset { [weights, config] request in
            let files = ["transformer/w.safetensors": weights, "vae/config.json": config]
            guard case let .body(200, _, data) = Self.serve(request, files: files) else { return Self.serve(request, files: files) }
            return .slow(data: data, seconds: 0.5)
        }
    }

    func waitForRequests(_ count: Int) async throws {
        for _ in 0..<100 where StubProtocol.requests.count < count { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertGreaterThanOrEqual(StubProtocol.requests.count, count)
    }

    func testACallerWaitingForAnotherDownloadCanBeCancelled() async throws {
        serveSlowly()
        let downloader = downloader()
        let (catalog, variant) = (try catalog, try variant)
        let owner = Task { try await downloader.download(variant, catalog: catalog) { _ in } }
        try await waitForRequests(1)
        let joiner = Task { try await downloader.download(variant, catalog: catalog) { _ in } }
        try await Task.sleep(for: .milliseconds(100))

        let cancelledAt = Date()
        joiner.cancel()
        do {
            try await joiner.value
            XCTFail("the joiner should have been cancelled")
        } catch {
            XCTAssertEqual(error as? DownloadError, .cancelled)
        }
        XCTAssertLessThan(Date().timeIntervalSince(cancelledAt), 0.3, "the joiner did not wait for the other download")

        // The other caller's download was not cancelled with it.
        try await owner.value
        XCTAssertTrue(store.isInstalled(fixtureComponent))
        XCTAssertEqual(StubProtocol.requests.count, 2, "one request per file, none from the joiner")
    }

    func testACallerWaitingForAnotherDownloadSeesItsProgress() async throws {
        // Three files of 100 bytes: the second caller joins while the first is still being fetched, so the other two
        // are what it still waits for, and each one that arrives moves its progress.
        let parts = (0..<3).map { Fixture.bytes(100, seed: UInt8($0 + 20)) }
        let component = Fixture.component("multi", installPath: "org/multi", files: parts.enumerated().map {
            Fixture.file("part\($0.offset).bin", content: $0.element)
        })
        let catalog = try ModelCatalog(components: [component], variants: [Fixture.variant("m", components: ["multi"])])
        let variant = try XCTUnwrap(catalog.variant(id: "m"))
        let files = Dictionary(uniqueKeysWithValues: parts.enumerated().map { ("part\($0.offset).bin", $0.element) })
        StubProtocol.reset { request in
            guard case let .body(200, _, data) = Self.serve(request, files: files) else { return Self.serve(request, files: files) }
            return .slow(data: data, seconds: 0.4)
        }
        let downloader = downloader()
        let owner = Task { try await downloader.download(variant, catalog: catalog) { _ in } }
        try await waitForRequests(1)
        let log = FractionLog()
        let joiner = Task { try await downloader.download(variant, catalog: catalog) { log.append($0) } }
        try await owner.value
        try await joiner.value
        XCTAssertTrue(log.values.contains { $0 > 0 && $0 < 1 }, "progress while waiting: \(log.values)")
        XCTAssertEqual(log.values.last, 1)
        XCTAssertEqual(StubProtocol.requests.count, 3, "the joiner made no requests")
    }
}
