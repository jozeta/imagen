import Foundation
import XCTest
@testable import ImagenCore

/// A verified model zip is checked, unpacked by `ditto` into a temporary folder inside the component's folder, walked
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

    func unpack(ditto: ((URL, URL) throws -> Void)? = nil) throws {
        try Unpacker.unpack(zipURL, file: fixture.archive, into: folder, ditto: ditto ?? Unpacker.runDitto)
    }

    func folderContents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// Runs the real `ditto`, then `tamper` on what it unpacked (the temporary folder), as a hostile archive could.
    func tampering(_ tamper: @escaping (URL) throws -> Void) -> (URL, URL) throws -> Void {
        { zip, destination in
            try Unpacker.runDitto(zip, destination)
            try tamper(destination.appendingPathComponent(self.fixture.top))
        }
    }

    func assertRefused(_ expected: ArchiveError, ditto: @escaping (URL, URL) throws -> Void, line: UInt = #line) throws {
        XCTAssertThrowsError(try unpack(ditto: ditto), line: line) {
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

    func testDittoGetsAFixedArgumentListAndAFreshTempFolder() throws {
        var seen: (URL, URL)?
        try unpack { zip, destination in
            seen = (zip, destination)
            try Unpacker.runDitto(zip, destination)
        }
        let (zip, destination) = try XCTUnwrap(seen)
        XCTAssertEqual(zip, zipURL)
        XCTAssertEqual(destination.deletingLastPathComponent().standardizedFileURL, folder.standardizedFileURL)
        XCTAssertTrue(destination.lastPathComponent.hasPrefix(".imagen-unpack-"))
        XCTAssertEqual(Unpacker.dittoArguments(zip: zip, destination: destination),
                       ["-x", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", zip.path, destination.path])
    }

    func testAPlantedLinkIsRefusedAndNothingMoves() throws {
        try assertRefused(.link("\(fixture.top)/Data/link"), ditto: tampering { top in
            try FileManager.default.createSymbolicLink(atPath: top.appendingPathComponent("Data/link").path,
                                                       withDestinationPath: "/etc")
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: topURL.path))
    }

    func testALinkInPlaceOfAnExpectedFileOrFolderIsRefused() throws {
        let manifest = "\(fixture.top)/Manifest.json"
        try assertRefused(.link(manifest), ditto: tampering { top in
            let url = top.appendingPathComponent("Manifest.json")
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: "/etc/hosts")
        })
        try assertRefused(.link("\(fixture.top)/Data"), ditto: tampering { top in
            let url = top.appendingPathComponent("Data")
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: "/tmp")
        })
    }

    func testAnExtraOrMissingFileAfterDittoIsRefused() throws {
        try assertRefused(.unexpected("\(fixture.top)/extra.bin"), ditto: tampering { top in
            try Data([1]).write(to: top.appendingPathComponent("extra.bin"))
        })
        try assertRefused(.unexpected("stray"), ditto: { zip, destination in
            try Unpacker.runDitto(zip, destination)
            try Data([1]).write(to: destination.appendingPathComponent("stray"))
        })
        try assertRefused(.missing("\(fixture.top)/Manifest.json"), ditto: tampering { top in
            try FileManager.default.removeItem(at: top.appendingPathComponent("Manifest.json"))
        })
        try assertRefused(.unexpected("\(fixture.top)/Data/Empty"), ditto: tampering { top in
            try FileManager.default.createDirectory(at: top.appendingPathComponent("Data/Empty"),
                                                    withIntermediateDirectories: false)
        })
    }

    func testAChangedByteIsRefused() throws {
        let manifest = "\(fixture.top)/Manifest.json"
        try assertRefused(.hashMismatch(manifest), ditto: tampering { top in
            var data = try Data(contentsOf: top.appendingPathComponent("Manifest.json"))
            data[0] ^= 1
            try data.write(to: top.appendingPathComponent("Manifest.json"))
        })
        try assertRefused(.sizeMismatch(manifest), ditto: tampering { top in
            try Data([1]).write(to: top.appendingPathComponent("Manifest.json"))
        })
    }

    func testAnOlderTopFolderStaysWhenTheNewOneIsRefused() throws {
        try FileManager.default.createDirectory(at: topURL, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: topURL.appendingPathComponent("old.txt"))
        try assertRefused(.unexpected("\(fixture.top)/extra.bin"), ditto: tampering { top in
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
        try assertRefused(.unreadable, ditto: { _, _ in throw ArchiveError.unreadable })
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path), "removed on a failing run too")
    }

    func testABadDirectoryIsRefusedBeforeDittoRuns() throws {
        try ZipFixture.write([.folder(fixture.top), .file("\(fixture.top)/../x", Data([1]))], to: zipURL)
        var ran = false
        try assertRefused(.unsafeName("\(fixture.top)/../x"), ditto: { _, _ in ran = true })
        XCTAssertFalse(ran)
        try ZipFixture.write([.file("\(fixture.top)/link", Data("/etc".utf8), mode: 0o120777)], to: zipURL)
        try assertRefused(.link("\(fixture.top)/link"), ditto: { _, _ in ran = true })
        XCTAssertFalse(ran)
    }

    func testDittoFailingIsUnreadable() throws {
        try Data("not a zip".utf8).write(to: scratch.appendingPathComponent("bad.zip"))
        XCTAssertThrowsError(try Unpacker.runDitto(scratch.appendingPathComponent("bad.zip"),
                                                   scratch.appendingPathComponent("out"))) {
            XCTAssertEqual($0 as? ArchiveError, .unreadable)
        }
        try assertRefused(.unreadable, ditto: { _, _ in throw CocoaError(.fileReadUnknown) })
    }

    func testCancellingBetweenStepsStopsAndCleansUp() async throws {
        let fixture = fixture!, zipURL = zipURL, folder = folder!
        let task = Task {
            try Unpacker.unpack(zipURL, file: fixture.archive, into: folder) { zip, destination in
                try Unpacker.runDitto(zip, destination)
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
