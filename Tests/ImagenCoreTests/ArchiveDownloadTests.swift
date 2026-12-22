import Foundation
import XCTest
@testable import ImagenCore

/// Downloading a model that ships as a zip: the zip is fetched and verified like any file, then unpacked and checked;
/// the marker is written only after that. The stub server stands in for Hugging Face; nothing touches the network.
final class ArchiveDownloadTests: XCTestCase {
    var store: ModelStore!
    var fixture: ArchiveFixture!
    var scratch: URL!

    override func setUpWithError() throws {
        scratch = try DownloadFixtures.temporaryRoot(self)
        fixture = try ArchiveFixture.make(in: scratch)
        store = ModelStore(root: scratch.appendingPathComponent("Models"))
        let files = [fixture.archive.path: fixture.zip]
        StubProtocol.reset { ModelDownloaderTests.serve($0, files: files) }
    }

    func catalog(_ component: ModelComponent? = nil) throws -> ModelCatalog {
        try ModelCatalog(components: [component ?? fixture.component], variants: [fixture.variant()])
    }

    func downloader(diskSpace: @escaping @Sendable (URL) -> Int64 = { _ in 1 << 50 },
                    unpack: ArchiveUnpack? = nil) -> ModelDownloader {
        ModelDownloader(store: store, session: StubProtocol.session(), diskSpace: diskSpace,
                        writeChunk: { try $0.write(contentsOf: $1) }, unpack: unpack ?? ModelDownloader.unpackArchive)
    }

    func download(_ downloader: ModelDownloader? = nil, component: ModelComponent? = nil) async throws {
        let catalog = try catalog(component)
        try await (downloader ?? self.downloader()).download(fixture.variant(), catalog: catalog) { _ in }
    }

    var folder: URL { store.directory(for: fixture.component) }

    func folderContents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    func testADownloadUnpacksAndStampsEveryFile() async throws {
        try await download()
        XCTAssertEqual(store.state(of: fixture.component), .installed)
        for file in fixture.inner {
            XCTAssertEqual(try Data(contentsOf: store.fileURL(file, of: fixture.component)), fixture.contents[file.path])
        }
        let marker = try JSONDecoder().decode(ModelStore.Marker.self,
                                              from: try Data(contentsOf: store.markerURL(of: fixture.component)))
        XCTAssertEqual(Set(marker.files.keys), Set(fixture.component.installedFiles.map(\.installRelativePath)))
        XCTAssertEqual(try folderContents(), [".imagen-complete", fixture.archive.path, fixture.top].sorted())

        let requests = StubProtocol.requests
        XCTAssertEqual(requests.map(\.url.lastPathComponent), [fixture.archive.path])
        XCTAssertTrue(requests.allSatisfy { $0.url.host == "huggingface.co" && $0.headers["Authorization"] == nil })
    }

    func testAnInnerFileThatDiffersIsADamagedArchive() async throws {
        var component = fixture.component
        component.files[0].unpack?[0].sha256 = String(repeating: "0", count: 64)
        do {
            try await download(component: component)
            XCTFail("expected badArchive")
        } catch {
            XCTAssertEqual(error as? DownloadError, .badArchive(file: fixture.archive.path))
        }
        XCTAssertEqual(store.state(of: component), .missing)
        XCTAssertEqual(try folderContents(), [fixture.archive.path], "the zip matched its pin, so it stays; no temp")
        XCTAssertEqual(try Data(contentsOf: store.fileURL(fixture.archive, of: component)), fixture.zip)
    }

    /// A full disk while unpacking is a disk problem, not a damaged archive.
    func testAFullDiskWhileUnpackingIsNotEnoughDisk() async throws {
        let unpack: ArchiveUnpack = { _, _, _ in throw POSIXError(.ENOSPC) }
        do {
            try await download(downloader(diskSpace: { _ in 1 << 50 }, unpack: unpack))
            XCTFail("expected notEnoughDisk")
        } catch let DownloadError.notEnoughDisk(needed, available) {
            XCTAssertEqual(needed, fixture.inner.reduce(0) { $0 + $1.size })
            XCTAssertEqual(available, 1 << 50)
        }
        let cocoa: ArchiveUnpack = { _, _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        do {
            try await download(downloader(unpack: cocoa))
            XCTFail("expected notEnoughDisk")
        } catch {
            guard case DownloadError.notEnoughDisk = error else { return XCTFail("\(error)") }
        }
    }

    func testAZipInPlaceIsUnpackedWithoutARequest() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try fixture.zip.write(to: store.fileURL(fixture.archive, of: fixture.component))
        try await download()
        XCTAssertEqual(StubProtocol.requests.count, 0)
        XCTAssertEqual(store.state(of: fixture.component), .installed)
    }

    func testAReplacedInnerFileIsReinstalledFromTheKeptZip() async throws {
        try fixture.install(in: store)
        let manifest = try XCTUnwrap(fixture.inner.first { $0.path.hasSuffix("Manifest.json") })
        let url = store.fileURL(manifest, of: fixture.component)
        var data = try Data(contentsOf: url)
        data[0] ^= 1
        try data.write(to: url)
        let passed = try await ModelCheck.run([fixture.component], in: store) { _ in }
        XCTAssertFalse(passed)
        XCTAssertEqual(store.bytesToDownload(fixture.variant(), in: try catalog()), Int64(fixture.zip.count))

        try await download()
        XCTAssertEqual(StubProtocol.requests.count, 0)
        XCTAssertEqual(try Data(contentsOf: url), fixture.contents[manifest.path])
        XCTAssertEqual(store.state(of: fixture.component), .installed)
    }

    func testCancellingDuringTheUnpackLeavesNoMarkerAndNoTemp() async throws {
        let started = expectation(description: "unpack started")
        let unpack: ArchiveUnpack = { archive, file, folder in
            try Unpacker.unpack(archive, file: file, into: folder) { entries, zip, destination in
                started.fulfill()
                let deadline = Date(timeIntervalSinceNow: 5)
                while !Task.isCancelled, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
                try Unpacker.extractEntries(entries, zip, destination)
            }
        }
        let downloader = downloader(unpack: unpack)
        let catalog = try catalog(), variant = fixture.variant()
        let task = Task { try await downloader.download(variant, catalog: catalog) { _ in } }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        do {
            try await task.value
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertEqual(error as? DownloadError, .cancelled)
        }
        XCTAssertEqual(try folderContents(), [fixture.archive.path])
    }

    func testTheDiskNeedCountsTheUnpackedAndCompiledFiles() async throws {
        let unpacked = fixture.inner.reduce(Int64(0)) { $0 + $1.size }
        let needed = Int64(fixture.zip.count) + ModelDownloader.diskMargin + 2 * unpacked
        do {
            try await download(downloader(diskSpace: { _ in needed - 1 }))
            XCTFail("expected notEnoughDisk")
        } catch {
            XCTAssertEqual(error as? DownloadError, .notEnoughDisk(needed: needed, available: needed - 1))
        }
        try await download(downloader(diskSpace: { _ in needed }))
        XCTAssertEqual(store.state(of: fixture.component), .installed)
    }

    @MainActor
    func testTheDamagedArchiveMessage() {
        XCTAssertEqual(StudioState.message(for: DownloadError.badArchive(file: "m.zip")),
                       "The downloaded model was damaged. Download it again.")
    }
}
