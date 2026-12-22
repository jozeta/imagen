import Foundation
import XCTest
@testable import ImagenCore

/// A verified model zip is checked, extracted (`ZipExtractor`) into a temporary folder inside the component's folder, walked
/// without following links, hashed, and only then moved into place whole. Nothing is left behind on any path.
final class UnpackerTests: XCTestCase {
    var scratch: URL!
    var folder: URL!
    var fixture: ArchiveFixture!
    var zipURL: URL { folder.appendingPathComponent(fixture.archive.installRelativePath) }
    var topURL: URL { folder.appendingPathComponent(fixture.top) }

    override func setUpWithError() throws {
        scratch = try DownloadFixtures.temporaryRoot(self)
        fixture = try ArchiveFixture.make(in: scratch)
        folder = scratch.appendingPathComponent("component", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try fixture.zip.write(to: zipURL)
    }

    func unpack(extract: Unpacker.Extract? = nil) throws {
        try Unpacker.unpack(zipURL, file: fixture.archive, into: folder, extract: extract ?? Unpacker.extractEntries)
    }

    func folderContents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// Runs the real extraction, then `tamper` on what it wrote (the temporary folder), as a flaw in it could.
    func tampering(_ tamper: @escaping (URL) throws -> Void) -> Unpacker.Extract {
        { entries, zip, destination in
            try Unpacker.extractEntries(entries, zip, destination)
            try tamper(destination.appendingPathComponent(self.fixture.top))
        }
    }

    func assertRefused(_ expected: ArchiveError, extract: @escaping Unpacker.Extract, line: UInt = #line) throws {
        XCTAssertThrowsError(try unpack(extract: extract), line: line) {
            XCTAssertEqual($0 as? ArchiveError, expected, line: line)
        }
        XCTAssertFalse(try folderContents().contains { $0.hasPrefix(".imagen-unpack-") }, "temp removed", line: line)
    }

    func testAGoodZipInstallsItsTopFolder() throws {
        try unpack()
        XCTAssertEqual(try folderContents(), [fixture.archive.installRelativePath, fixture.top].sorted())
        for file in fixture.inner {
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(file.path)), fixture.contents[file.path])
        }
    }

    func testExtractionGetsTheListedEntriesAndAFreshTempFolder() throws {
        var seenEntries: [ZipEntry] = [], seenZip: URL?, seenDestination: URL?
        try unpack { entries, zip, destination in
            (seenEntries, seenZip, seenDestination) = (entries, zip, destination)
            try Unpacker.extractEntries(entries, zip, destination)
        }
        let entries = seenEntries, destination = try XCTUnwrap(seenDestination)
        XCTAssertEqual(seenZip, zipURL)
        XCTAssertEqual(Set(entries.filter { !$0.isDirectory }.map(\.name)), Set(fixture.inner.map(\.path)))
        XCTAssertEqual(destination.deletingLastPathComponent().standardizedFileURL, folder.standardizedFileURL)
        XCTAssertTrue(destination.lastPathComponent.hasPrefix(".imagen-unpack-"))
    }

    func testAPlantedLinkIsRefusedAndNothingMoves() throws {
        try assertRefused(.link("\(fixture.top)/Data/link"), extract: tampering { top in
            try FileManager.default.createSymbolicLink(atPath: top.appendingPathComponent("Data/link").path,
                                                       withDestinationPath: "/etc")
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: topURL.path))
    }

    func testALinkInPlaceOfAnExpectedFileOrFolderIsRefused() throws {
        let manifest = "\(fixture.top)/Manifest.json"
        try assertRefused(.link(manifest), extract: tampering { top in
            let url = top.appendingPathComponent("Manifest.json")
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: "/etc/hosts")
        })
        try assertRefused(.link("\(fixture.top)/Data"), extract: tampering { top in
            let url = top.appendingPathComponent("Data")
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: "/tmp")
        })
    }

    func testAnExtraOrMissingFileAfterExtractionIsRefused() throws {
        try assertRefused(.unexpected("\(fixture.top)/extra.bin"), extract: tampering { top in
            try Data([1]).write(to: top.appendingPathComponent("extra.bin"))
        })
        try assertRefused(.unexpected("stray"), extract: { entries, zip, destination in
            try Unpacker.extractEntries(entries, zip, destination)
            try Data([1]).write(to: destination.appendingPathComponent("stray"))
        })
        try assertRefused(.missing("\(fixture.top)/Manifest.json"), extract: tampering { top in
            try FileManager.default.removeItem(at: top.appendingPathComponent("Manifest.json"))
        })
        try assertRefused(.unexpected("\(fixture.top)/Data/Empty"), extract: tampering { top in
            try FileManager.default.createDirectory(at: top.appendingPathComponent("Data/Empty"),
                                                    withIntermediateDirectories: false)
        })
    }

    func testAChangedByteIsRefused() throws {
        let manifest = "\(fixture.top)/Manifest.json"
        try assertRefused(.hashMismatch(manifest), extract: tampering { top in
            var data = try Data(contentsOf: top.appendingPathComponent("Manifest.json"))
            data[0] ^= 1
            try data.write(to: top.appendingPathComponent("Manifest.json"))
        })
        try assertRefused(.sizeMismatch(manifest), extract: tampering { top in
            try Data([1]).write(to: top.appendingPathComponent("Manifest.json"))
        })
    }

    func testAnOlderTopFolderStaysWhenTheNewOneIsRefused() throws {
        try FileManager.default.createDirectory(at: topURL, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: topURL.appendingPathComponent("old.txt"))
        try assertRefused(.unexpected("\(fixture.top)/extra.bin"), extract: tampering { top in
            try Data([1]).write(to: top.appendingPathComponent("extra.bin"))
        })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: topURL.path), ["old.txt"])
    }

    func testAnExistingTopFolderIsReplacedWhole() throws {
        try FileManager.default.createDirectory(at: topURL.appendingPathComponent("Data"), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: topURL.appendingPathComponent("Data/old.txt"))
        try Data("old".utf8).write(to: topURL.appendingPathComponent("Manifest.json"))
        try unpack()
        XCTAssertFalse(FileManager.default.fileExists(atPath: topURL.appendingPathComponent("Data/old.txt").path))
        let manifest = "\(fixture.top)/Manifest.json"
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(manifest)), fixture.contents[manifest])
        XCTAssertEqual(try folderContents(), [fixture.archive.installRelativePath, fixture.top].sorted())
    }

    func testALinkWhereTheTopFolderGoesIsReplacedNotFollowed() throws {
        let elsewhere = scratch.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: elsewhere.appendingPathComponent("keep.txt"))
        try FileManager.default.createSymbolicLink(at: topURL, withDestinationURL: elsewhere)
        try unpack()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path), ["keep.txt"])
        let attributes = try FileManager.default.attributesOfItem(atPath: topURL.path)
        XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeDirectory)
    }

    func testStaleTempFoldersAreRemoved() throws {
        let stale = folder.appendingPathComponent(".imagen-unpack-old", isDirectory: true)
        try FileManager.default.createDirectory(at: stale.appendingPathComponent("x"), withIntermediateDirectories: true)
        try unpack()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        try assertRefused(.unreadable, extract: { _, _, _ in throw ArchiveError.unreadable })
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path), "removed on a failing run too")
    }

    /// An old tree parked by a swap that crashed before removing it goes at the next unpack too.
    func testStaleParkedTreesAreRemoved() throws {
        let parked = folder.appendingPathComponent(".imagen-old-crashed", isDirectory: true)
        try FileManager.default.createDirectory(at: parked.appendingPathComponent("x"), withIntermediateDirectories: true)
        try unpack()
        XCTAssertFalse(FileManager.default.fileExists(atPath: parked.path))
    }

    func testABadDirectoryIsRefusedBeforeDittoRuns() throws {
        try ZipFixture.write([.folder(fixture.top), .file("\(fixture.top)/../x", Data([1]))], to: zipURL)
        var ran = false
        try assertRefused(.unsafeName("\(fixture.top)/../x"), extract: { _, _, _ in ran = true })
        XCTAssertFalse(ran)
        try ZipFixture.write([.file("\(fixture.top)/link", Data("/etc".utf8), mode: 0o120777)], to: zipURL)
        try assertRefused(.link("\(fixture.top)/link"), extract: { _, _, _ in ran = true })
        XCTAssertFalse(ran)
    }

    func testExtractionFailingIsUnreadableButAFullDiskIsPassedOn() throws {
        try assertRefused(.unreadable, extract: { _, _, _ in throw CocoaError(.fileReadUnknown) })
        XCTAssertThrowsError(try unpack(extract: { _, _, _ in throw POSIXError(.ENOSPC) })) {
            XCTAssertEqual(($0 as? POSIXError)?.code, .ENOSPC)
        }
        XCTAssertFalse(try folderContents().contains { $0.hasPrefix(".imagen-unpack-") })
    }

    func testCancellingBetweenStepsStopsAndCleansUp() async throws {
        let fixture = fixture!, zipURL = zipURL, folder = folder!
        let task = Task {
            try Unpacker.unpack(zipURL, file: fixture.archive, into: folder) { entries, zip, destination in
                try Unpacker.extractEntries(entries, zip, destination)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            try await task.value
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertEqual(error as? DownloadError, .cancelled)
        }
        XCTAssertEqual(try folderContents(), [fixture.archive.installRelativePath])
    }

    func testAFileThatIsntAnArchiveIsRefused() {
        var plain = fixture.archive
        plain.unpack = nil
        XCTAssertThrowsError(try Unpacker.unpack(zipURL, file: plain, into: folder)) {
            XCTAssertEqual($0 as? ArchiveError, .unexpected(plain.path))
        }
    }
}
