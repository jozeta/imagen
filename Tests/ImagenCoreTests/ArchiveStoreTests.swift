import Foundation
import XCTest
@testable import ImagenCore

/// A component with a model zip counts as installed only with the zip and every unpacked file in place under the
/// marker's stamps; a changed unpacked file is hashed again before it counts.
final class ArchiveStoreTests: XCTestCase {
    var store: ModelStore!
    var fixture: ArchiveFixture!
    var catalog: ModelCatalog!

    override func setUpWithError() throws {
        let scratch = try DownloadFixtures.temporaryRoot(self)
        fixture = try ArchiveFixture.make(in: scratch)
        store = ModelStore(root: scratch.appendingPathComponent("Models"))
        catalog = try ModelCatalog(components: [fixture.component], variants: [fixture.variant()])
    }

    var manifest: ModelFile { fixture.inner.first { $0.path.hasSuffix("Manifest.json") }! }
    func url(_ file: ModelFile) -> URL { store.fileURL(file, of: fixture.component) }

    func testTheZipAndItsFilesUnderAStampedMarkerAreInstalled() throws {
        try fixture.install(in: store)
        XCTAssertEqual(store.state(of: fixture.component), .installed)
        XCTAssertTrue(store.isInstalled(fixture.variant(), in: catalog))
        let data = try Data(contentsOf: store.markerURL(of: fixture.component))
        let marker = try JSONDecoder().decode(ModelStore.Marker.self, from: data)
        XCTAssertEqual(Set(marker.files.keys), Set(fixture.component.installedFiles.map(\.installRelativePath)))
        XCTAssertEqual(marker.files.count, 4)
    }

    func testATouchedInnerFileIsUnchecked() throws {
        try fixture.install(in: store)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)],
                                              ofItemAtPath: url(manifest).path)
        XCTAssertEqual(store.state(of: fixture.component), .unchecked)
        XCTAssertTrue(store.isPresent(fixture.variant(), in: catalog))
    }

    func testAMissingInnerFileIsMissing() throws {
        try fixture.install(in: store)
        try FileManager.default.removeItem(at: url(manifest))
        XCTAssertEqual(store.state(of: fixture.component), .missing)
        XCTAssertNil(store.currentStamps(of: fixture.component))
    }

    func testAnInnerFileThatIsALinkIsMissing() throws {
        try fixture.install(in: store)
        let target = url(manifest).deletingLastPathComponent().appendingPathComponent("real.json")
        try FileManager.default.moveItem(at: url(manifest), to: target)
        try FileManager.default.createSymbolicLink(at: url(manifest), withDestinationURL: target)
        XCTAssertEqual(store.state(of: fixture.component), .missing)
    }

    func testBytesToDownloadCountOnlyTheZip() throws {
        XCTAssertEqual(store.bytesToDownload(fixture.variant(), in: catalog), Int64(fixture.zip.count))
        try fixture.install(in: store, marker: false)
        for file in fixture.inner { try FileManager.default.removeItem(at: url(file)) }
        XCTAssertEqual(store.bytesToDownload(fixture.variant(), in: catalog), 0, "the zip is in place")
    }

    func testAFailedInnerFileCountsTheZipInFull() async throws {
        try fixture.install(in: store)
        var data = try Data(contentsOf: url(manifest))
        data[0] ^= 1
        try data.write(to: url(manifest))
        XCTAssertEqual(store.state(of: fixture.component), .unchecked)

        let counter = ModelCheckTests.HashCounter()
        let passed = try await ModelCheck.run([fixture.component], in: store, hash: counter.hash) { _ in }
        XCTAssertFalse(passed)
        XCTAssertTrue(counter.hashed.contains("Manifest.json"))
        XCTAssertEqual(store.state(of: fixture.component), .missing, "the marker is gone")
        XCTAssertTrue(store.failedHash(manifest, of: fixture.component))
        XCTAssertEqual(store.bytesToDownload(fixture.variant(), in: catalog), Int64(fixture.zip.count))
    }

    func testTheCheckHashesInnerFilesAndRestamps() async throws {
        try fixture.install(in: store)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)],
                                              ofItemAtPath: url(manifest).path)
        let counter = ModelCheckTests.HashCounter()
        let progress = ProgressLog()
        let passed = try await ModelCheck.run([fixture.component], in: store, hash: counter.hash) { progress.add($0) }
        XCTAssertTrue(passed)
        XCTAssertEqual(Set(counter.hashed),
                       Set(fixture.component.installedFiles.map { URL(fileURLWithPath: $0.path).lastPathComponent }))
        XCTAssertEqual(store.state(of: fixture.component), .installed)
        XCTAssertEqual(progress.values.last, 1)
        // Progress counts the unpacked files' bytes too (the zip, hashed first, is one small chunk here).
        let zipShare = Double(fixture.zip.count) / Double(fixture.component.installedFiles.reduce(0) { $0 + $1.size })
        XCTAssertEqual(progress.values[1], zipShare, accuracy: 1e-9, "after the zip, its share of every installed byte")
    }

    final class ProgressLog: @unchecked Sendable {
        private let lock = NSLock()
        private var log: [Double] = []
        var values: [Double] { lock.withLock { log } }
        func add(_ value: Double) { lock.withLock { log.append(value) } }
    }
}
