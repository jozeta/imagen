import Darwin
import Foundation
import XCTest
@testable import ImagenCore

/// The unpacker's own extraction: each listed entry's exact bytes, inflated to exactly its size with its CRC-32, written
/// at its listed name with fixed modes, never through a link and never over a file. The crafted zips mirror the ones
/// that showed ditto unpacking more than the directory lists.
final class ZipExtractorTests: XCTestCase {
    let top = "m.mlpackage"
    var folder: URL!
    var destination: URL!

    override func setUpWithError() throws {
        folder = try DownloadFixtures.temporaryRoot(self)
        destination = folder.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
    }

    func extract(_ entries: [ZipFixture.Entry],
                 write: @escaping ZipExtractor.Write = ZipExtractor.writeAll) throws {
        let url = folder.appendingPathComponent("\(UUID().uuidString).zip")
        try ZipFixture.write(entries, to: url)
        try ZipExtractor.extract(try ZipDirectory.entries(of: url), from: url, into: destination, write: write)
    }

    /// Into a fresh destination each time (a refused extraction leaves what it wrote; the unpacker removes it).
    func assertUnreadable(_ entries: [ZipFixture.Entry], line: UInt = #line) {
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        XCTAssertThrowsError(try extract(entries), line: line) {
            XCTAssertEqual($0 as? ArchiveError, .unreadable, line: line)
        }
    }

    /// Every path under `destination`, folders with a trailing slash.
    func tree() -> [String] {
        let enumerator = FileManager.default.enumerator(atPath: destination.path)
        var paths: [String] = []
        while let path = enumerator?.nextObject() as? String {
            let isFolder = (enumerator?.fileAttributes?[.type] as? FileAttributeType) == .typeDirectory
            paths.append(isFolder ? path + "/" : path)
        }
        return paths.sorted()
    }

    func mode(_ path: String) -> mode_t {
        var info = stat()
        XCTAssertEqual(lstat(destination.appendingPathComponent(path).path, &info), 0)
        return info.st_mode & 0o7777
    }

    let content = Data((0..<5000).map { UInt8($0 % 251) })

    func testStoredAndDeflatedEntriesAreWrittenExactlyWithFixedModes() throws {
        var stored = ZipFixture.Entry.file("\(top)/Data/stored.bin", Data("stored".utf8), mode: 0o100600)
        stored.mode = 0o100600
        try extract([.folder(top), .deflated("\(top)/a.bin", content), stored])
        XCTAssertEqual(tree(), ["\(top)/", "\(top)/Data/", "\(top)/Data/stored.bin", "\(top)/a.bin"])
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("\(top)/a.bin")), content)
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("\(top)/Data/stored.bin")),
                       Data("stored".utf8))
        XCTAssertEqual(mode("\(top)/a.bin"), 0o644)
        XCTAssertEqual(mode("\(top)/Data/stored.bin"), 0o644, "the zip's mode isn't applied")
        XCTAssertEqual(mode("\(top)/"), 0o755)
        XCTAssertEqual(mode("\(top)/Data/"), 0o755)
    }

    /// A deflate stream that ends before the entry's bytes do: a reader stopping at the stream's end would go on to
    /// read what follows (here a stored record) as another file.
    func testAStreamEndingBeforeItsBytesIsRefused() {
        for hidden in ["\(top)/evil.bin", "evil.bin", "../trav.bin", "\(top)/a.bin"] {
            assertUnreadable([.folder(top), .deflated("\(top)/a.bin", content,
                                                       after: ZipFixture.storedRecord(hidden, Data("EVIL".utf8)))])
            XCTAssertFalse(tree().contains { $0.contains("evil") || $0.contains("trav") }, hidden)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("trav.bin").path))
    }

    func testAStreamCutShortIsRefused() {
        var cut = ZipFixture.Entry.deflated("\(top)/a.bin", content)
        cut.data = cut.data.prefix(cut.data.count / 2)
        assertUnreadable([.folder(top), cut, .file("\(top)/b.bin", Data("C".utf8))])
    }

    func testACRCThatDiffersIsRefused() {
        var deflated = ZipFixture.Entry.deflated("\(top)/a.bin", content)
        deflated.crc = 0x1234_5678
        assertUnreadable([.folder(top), deflated])
        var stored = ZipFixture.Entry.file("\(top)/b.bin", Data("B".utf8))
        stored.crc = 0x1234_5678
        assertUnreadable([.folder(top), stored])
    }

    func testMoreOrFewerBytesThanTheSizeAreRefused() {
        var short = ZipFixture.Entry.deflated("\(top)/a.bin", content)
        short.uncompressedSize = UInt32(content.count - 1)
        assertUnreadable([short])
        var long = ZipFixture.Entry.deflated("\(top)/a.bin", content)
        long.uncompressedSize = UInt32(content.count + 1)
        assertUnreadable([long])
    }

    /// A Unicode-path extra field (which some unpackers use instead of the name) refuses the archive: nothing is written.
    func testAnExtraFieldThatCouldRenameAnEntryIsRefused() {
        let renamed = Data([1, 0, 0, 0, 0]) + Data("../renamed.bin".utf8)
        var entry = ZipFixture.Entry.deflated("\(top)/a.bin", content)
        entry.extra = ZipFixture.extraField(0x7075, renamed)
        XCTAssertThrowsError(try extract([.folder(top), entry]))
        XCTAssertEqual(tree(), [])
    }

    func testNothingIsWrittenThroughALinkOrOverAFile() throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("elsewhere"),
                                                withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: destination.appendingPathComponent(top),
                                                   withDestinationURL: folder.appendingPathComponent("elsewhere"))
        XCTAssertThrowsError(try extract([.file("\(top)/a.bin", Data("A".utf8))]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("elsewhere").path),
                       [])
        try FileManager.default.removeItem(at: destination.appendingPathComponent(top))
        try FileManager.default.createDirectory(at: destination.appendingPathComponent(top),
                                                withIntermediateDirectories: false)
        try Data("keep".utf8).write(to: destination.appendingPathComponent("\(top)/a.bin"))
        XCTAssertThrowsError(try extract([.file("\(top)/a.bin", Data("A".utf8))]))
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("\(top)/a.bin")), Data("keep".utf8))
    }

    func testAWriteErrorIsPassedOn() {
        XCTAssertThrowsError(try extract([.deflated("\(top)/a.bin", content)],
                                         write: { _, _ in throw POSIXError(.ENOSPC) })) {
            XCTAssertEqual(($0 as? POSIXError)?.code, .ENOSPC)
        }
    }

    func testCancellingStopsBetweenChunks() async throws {
        let url = folder.appendingPathComponent("big.zip")
        // Bytes that don't compress, so the entry spans several chunks.
        var seed: UInt32 = 1
        let noise = Data((0..<(3 << 20)).map { _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: seed >> 24)
        })
        try ZipFixture.write([.deflated("\(top)/a.bin", noise)], to: url)
        let entries = try ZipDirectory.entries(of: url), destination = destination!
        let task = Task {
            try ZipExtractor.extract(entries, from: url, into: destination) { descriptor, bytes in
                withUnsafeCurrentTask { $0?.cancel() }
                try ZipExtractor.writeAll(descriptor, bytes)
            }
        }
        do {
            try await task.value
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertEqual(error as? DownloadError, .cancelled)
        }
    }
}
