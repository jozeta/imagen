import Foundation
import XCTest
@testable import ImagenCore

/// A model zip's central directory is read and checked before anything is unpacked: names, entry types, the exact set
/// of files and their sizes. Every zip here is built at run time in a temporary folder.
final class ZipDirectoryTests: XCTestCase {
    let top = "m.mlpackage"
    var folder: URL!
    var expected: [ModelFile] = []
    var contents: [String: Data] = [:]

    override func setUpWithError() throws {
        folder = try DownloadFixtures.temporaryRoot(self)
        let package = try ZipFixture.package(in: folder.appendingPathComponent("src"), top: top)
        expected = package.files
        contents = package.contents
    }

    /// A zip with a folder entry per parent and every expected file, plus `extra` entries, as a tool would write it.
    func goodEntries() -> [ZipFixture.Entry] {
        [.folder(top), .folder("\(top)/Data"), .folder("\(top)/Data/com.apple.CoreML"),
         .folder("\(top)/Data/com.apple.CoreML/weights")]
            + expected.map { .file($0.path, contents[$0.path]!) }
    }

    func zip(_ entries: [ZipFixture.Entry], ending: ZipFixture.Ending = .plain, comment: Data = Data()) throws -> URL {
        let url = folder.appendingPathComponent("\(UUID().uuidString).zip")
        try ZipFixture.write(entries, to: url, ending: ending, comment: comment)
        return url
    }

    func check(_ entries: [ZipFixture.Entry], ending: ZipFixture.Ending = .plain) throws {
        let listed = try ZipDirectory.entries(of: try zip(entries, ending: ending))
        try ZipDirectory.validate(listed, expected: expected, top: top)
    }

    func assertRefuses(_ entries: [ZipFixture.Entry], _ expected: ArchiveError, ending: ZipFixture.Ending = .plain,
                       line: UInt = #line) {
        XCTAssertThrowsError(try check(entries, ending: ending), line: line) {
            XCTAssertEqual($0 as? ArchiveError, expected, line: line)
        }
    }

    // MARK: - Reading

    func testARealDeflatedZipOfAPackagePasses() throws {
        let url = folder.appendingPathComponent("real.zip")
        try ZipFixture.zipTool(folder.appendingPathComponent("src/\(top)"), to: url)
        let entries = try ZipDirectory.entries(of: url)
        XCTAssertEqual(Set(entries.filter { !$0.isDirectory }.map(\.name)), Set(expected.map(\.path)))
        for entry in entries where !entry.isDirectory {
            XCTAssertEqual(entry.uncompressedSize, Int64(contents[entry.name]!.count))
            XCTAssertEqual(entry.unixMode.map { $0 & 0o170000 }, 0o100000)
        }
        XCTAssertNoThrow(try ZipDirectory.validate(entries, expected: expected, top: top))
    }

    func testACraftedZipIsReadAsWritten() throws {
        let entries = try ZipDirectory.entries(of: try zip(goodEntries()))
        XCTAssertEqual(entries.count, 7)
        XCTAssertEqual(entries[0].name, "\(top)/")
        XCTAssertEqual(entries[0].isDirectory, true)
        XCTAssertEqual(entries[0].unixMode, 0o040755)
        XCTAssertEqual(entries[0].uncompressedSize, 0)
        XCTAssertEqual(entries[0].dataOffset, 30 + entries[0].name.utf8.count, "the first record's data")
        XCTAssertEqual(entries[4].compressedSize, Int64(contents[expected[0].path]!.count))
        XCTAssertEqual(entries[4].crc, ZipFixture.crc32(contents[expected[0].path]!))
        XCTAssertEqual(entries[4].method, 0)
        XCTAssertEqual(entries[4].name, expected[0].path)
        XCTAssertEqual(entries[4].isDirectory, false)
        XCTAssertNoThrow(try check(goodEntries()))
    }

    /// A comment could hide a second end record that another reader might pick; the pinned zip has none.
    func testAZipWithACommentIsRefused() throws {
        XCTAssertThrowsError(try ZipDirectory.entries(of: try zip(goodEntries(), comment: Data("a comment".utf8)))) {
            XCTAssertEqual($0 as? ArchiveError, .unreadable)
        }
    }

    /// Unpackers apply a mode from any host (DOS, Unix, OS X, NTFS…), so one is read whatever the host says.
    func testModesAreReadFromEveryHost() throws {
        for host: UInt8 in [0, 3, 10, 19, 14] {
            var entries = goodEntries()
            entries[5].host = host
            entries[5].mode = 0o120777
            assertRefuses(entries, .link(expected[1].path))
        }
        var entries = goodEntries()
        entries[0].mode = nil
        entries[4].mode = nil
        let listed = try ZipDirectory.entries(of: try zip(entries))
        XCTAssertNil(listed[0].unixMode, "no mode at all")
        XCTAssertTrue(listed[0].isDirectory, "a trailing slash makes a folder")
        XCTAssertNil(listed[4].unixMode)
        XCTAssertFalse(listed[4].isDirectory)
        XCTAssertNoThrow(try check(entries))
    }

    func testTooManyEntriesAreRefused() throws {
        let many = (0..<65).map { ZipFixture.Entry.file("\(top)/f\($0)", Data([1])) }
        XCTAssertThrowsError(try ZipDirectory.entries(of: try zip(many))) {
            XCTAssertEqual($0 as? ArchiveError, .unexpected("65 entries"))
        }
        XCTAssertEqual(try ZipDirectory.entries(of: try zip(Array(many.prefix(64)))).count, 64)
    }

    func testATruncatedZipIsUnreadable() throws {
        let url = try zip(goodEntries())
        let data = try Data(contentsOf: url)
        for cut in [10, 22, data.count - 30] {
            try data.prefix(data.count - cut).write(to: url)
            XCTAssertThrowsError(try ZipDirectory.entries(of: url), "cut \(cut)") {
                XCTAssertEqual($0 as? ArchiveError, .unreadable)
            }
        }
        try Data().write(to: url)
        XCTAssertThrowsError(try ZipDirectory.entries(of: url)) { XCTAssertEqual($0 as? ArchiveError, .unreadable) }
        XCTAssertThrowsError(try ZipDirectory.entries(of: folder.appendingPathComponent("none.zip"))) {
            XCTAssertEqual($0 as? ArchiveError, .unreadable)
        }
    }

    func testZip64IsRefused() {
        assertRefuses(goodEntries(), .unreadable, ending: .zip64)
        var entries = goodEntries()
        entries[4].declaredSize = 0xFFFF_FFFF
        assertRefuses(entries, .unreadable)
        entries = goodEntries()
        // A zip64 extended information field (ID 1) on one entry.
        entries[4].extra = Data([0x01, 0x00, 0x08, 0x00, 0, 0, 0, 0, 0, 0, 0, 0])
        assertRefuses(entries, .unreadable)
    }

    /// The pinned zip carries only the extended timestamp (0x5455) and Unix ids (0x7875) fields, in both headers.
    func testOnlyTimestampAndUnixIdExtraFieldsAreAllowed() {
        let timestamp = ZipFixture.extraField(0x5455, Data([0x03, 1, 2, 3, 4]))
        let ids = ZipFixture.extraField(0x7875, Data([1, 4, 0xF5, 1, 0, 0, 4, 0x14, 0, 0, 0]))
        var entries = goodEntries()
        entries[4].extra = timestamp + ids
        entries[4].localExtra = ZipFixture.extraField(0x5455, Data([0x03, 1, 2, 3, 4, 1, 2, 3, 4])) + ids
        XCTAssertNoThrow(try check(entries))
        // A Unicode path field (which some unpackers use instead of the name) or an unknown one, in either header.
        for field in [ZipFixture.extraField(0x7075, Data([1, 0, 0, 0, 0]) + Data("../x".utf8)),
                      ZipFixture.extraField(0x9999, Data([1, 2]))] {
            entries = goodEntries()
            entries[4].extra = timestamp + field
            assertRefuses(entries, .unreadable)
            entries = goodEntries()
            entries[4].localExtra = field + ids
            assertRefuses(entries, .unreadable)
        }
    }

    func testExtraFieldsMustBeWellFormed() {
        var entries = goodEntries()
        entries[4].extra = Data([0x55, 0x54, 0x09, 0x00, 0x03])
        assertRefuses(entries, .unreadable)
        entries = goodEntries()
        entries[4].localExtra = Data([0x55, 0x54, 0x09, 0x00, 0x03])
        assertRefuses(entries, .unreadable)
    }

    func testMultiDiskAndAnOutsideDirectoryAreUnreadable() {
        assertRefuses(goodEntries(), .unreadable, ending: .multiDisk)
        assertRefuses(goodEntries(), .unreadable, ending: .directoryOutside)
    }

    func testEncryptedEntriesAreRefused() {
        var entries = goodEntries()
        entries[5].flags = 1
        assertRefuses(entries, .unreadable)
    }

    func testNamesThatArentUTF8AreRefused() throws {
        var entries = goodEntries()
        entries[5].name = "\(top)/caf\u{e9}"   // non-ASCII without the UTF-8 flag (bit 11): could be read as CP437
        assertRefuses(entries, .unreadable)
    }

    func testALocalHeaderThatNamesAnotherFileIsRefused() {
        var entries = goodEntries()
        entries[5].localName = "../evil"
        assertRefuses(entries, .unreadable)
    }

    // MARK: - Checking

    func testUnsafeNamesAreRefused() {
        for name in ["../x", "/x", "\(top)/a\\b", "\(top)/./x", "\(top)/../x", "\(top)//x", "\(top)/x\u{0}y", "",
                     // A combining mark makes "/" and "\" part of a larger character; the bytes still separate.
                     "\(top)/../\u{301}x", "/\u{301}x", "\(top)/a\\\u{301}b", "\(top)/./\u{301}"] {
            var entry = ZipFixture.Entry.file(name, Data([1]))
            if !name.allSatisfy(\.isASCII) { entry.flags = 0x800 }   // UTF-8 names say so
            assertRefuses(goodEntries() + [entry], .unsafeName(name))
        }
    }

    func testEntriesOutsideTheTopFolderAreUnexpected() {
        assertRefuses(goodEntries() + [.file("other/x", Data([1]))], .unexpected("other/x"))
        assertRefuses(goodEntries() + [.folder("__MACOSX")], .unexpected("__MACOSX/"))
        assertRefuses(goodEntries() + [.file(top, Data([1]))], .unexpected(top))
    }

    func testLinksAndSpecialFilesAreRefused() {
        assertRefuses(goodEntries() + [.file("\(top)/link", Data("/etc".utf8), mode: 0o120777)], .link("\(top)/link"))
        var entries = goodEntries()
        entries[5].mode = 0o120777
        assertRefuses(entries, .link(expected[1].path))
        assertRefuses(goodEntries() + [.file("\(top)/fifo", Data(), mode: 0o010644)], .unexpected("\(top)/fifo"))
        assertRefuses(goodEntries() + [.file("\(top)/x", Data(), mode: 0o000644)], .unexpected("\(top)/x"))
    }

    func testAFolderModeOnAFileNameOrTheReverseIsRefused() {
        var entries = goodEntries()
        entries[5].mode = 0o040755
        assertRefuses(entries, .unexpected(expected[1].path))
        entries = goodEntries()
        entries[0].mode = 0o100644
        assertRefuses(entries, .unexpected("\(top)/"))
    }

    func testAnExtraOrMissingFileIsRefused() {
        assertRefuses(goodEntries() + [.file("\(top)/extra.bin", Data([1]))], .unexpected("\(top)/extra.bin"))
        assertRefuses(goodEntries().filter { $0.name != expected[2].path }, .missing(expected[2].path))
        assertRefuses(goodEntries() + [.file(expected[0].path, contents[expected[0].path]!)], .unexpected(expected[0].path))
    }

    func testASizeThatDiffersIsRefused() {
        var entries = goodEntries()
        entries[6].data.append(1)
        assertRefuses(entries, .sizeMismatch(expected[2].path))
        entries = goodEntries()
        entries[1].data = Data([1, 2, 3])   // a folder with content
        assertRefuses(entries, .unexpected("\(top)/Data/"))
    }

    func testFoldersAreAllowedOnlyAsParentsOfExpectedFiles() {
        XCTAssertNoThrow(try check(goodEntries().filter { !$0.name.hasSuffix("/") }), "folder entries are optional")
        assertRefuses(goodEntries() + [.folder("\(top)/Empty")], .unexpected("\(top)/Empty/"))
        assertRefuses(goodEntries() + [.folder("\(top)/Data/com")], .unexpected("\(top)/Data/com/"))
    }
}
