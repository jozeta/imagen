import Foundation
import XCTest
@testable import ImagenCore

/// What the local records hold, not only what the directory lists: local records, their sizes and CRCs, data
/// descriptors, compression ratios, permission bits and how names compare.
extension ZipDirectoryTests {
    func testLocalRecordsMustAgreeWithTheDirectory() {
        var entries = goodEntries()
        entries[5].localCRC = 0xDEAD_BEEF
        assertRefuses(entries, .unreadable)
        entries = goodEntries()
        entries[6].declaredSize = UInt32(expected[2].size + 1)   // the directory's size only
        assertRefuses(entries, .unreadable)
    }

    func testARecordTheDirectoryDoesntListIsRefused() {
        var hidden = ZipFixture.Entry.file("\(top)/hidden.bin", Data([1, 2, 3]))
        hidden.hidden = true
        var entries = goodEntries()
        entries.insert(hidden, at: 5)
        assertRefuses(entries, .unreadable)
        // Hidden after the last listed record, just before the directory.
        assertRefuses(goodEntries() + [hidden], .unreadable)
    }

    func testTheDirectoryMustEndAtTheEndRecord() {
        assertRefuses(goodEntries(), .unreadable, ending: .gapAfterDirectory)
    }

    func testBytesNoRecordAccountsForAreRefused() {
        var entries = goodEntries()
        entries[4].trailing = Data([0, 0, 0, 0])
        assertRefuses(entries, .unreadable)
        entries = goodEntries()
        entries[6].trailing = Data([1])
        assertRefuses(entries, .unreadable)
    }

    func testDataDescriptorsAreRefused() throws {
        var entries = goodEntries()
        entries[5].flags = 0x08
        assertRefuses(entries, .unreadable)
        entries[5].flags = 0x2000   // a masked (encrypted) central directory
        assertRefuses(entries, .unreadable)
        let url = folder.appendingPathComponent("ditto.zip")
        try ZipFixture.dittoZip(folder.appendingPathComponent("src/\(top)"), to: url)
        XCTAssertThrowsError(try ZipDirectory.entries(of: url)) { XCTAssertEqual($0 as? ArchiveError, .unreadable) }
    }

    func testSizesThatCantBeTheDataAreRefused() {
        var entries = goodEntries()
        entries[5].uncompressedSize = UInt32(expected[1].size + 10)   // stored: must equal the bytes stored
        assertRefuses(entries, .unreadable)
        entries = goodEntries()
        entries[5].method = 8                                         // deflated beyond deflate's 1032:1
        entries[5].data = Data(repeating: 0, count: 10)
        entries[5].uncompressedSize = 20_000
        assertRefuses(entries, .unreadable)
    }

    /// Permission bits a model has no use for (setuid, setgid, sticky, group or other write) or that would block its
    /// removal mark an archive that wasn't made for this; the unpacker never applies a zip's modes anyway.
    func testUnsafeOrUnremovablePermissionsAreRefused() {
        for mode: UInt16 in [0o104644, 0o102644, 0o100664, 0o100646, 0o100444, 0o100244] {
            var entries = goodEntries()
            entries[5].mode = mode
            assertRefuses(entries, .mode(expected[1].path))
        }
        for mode: UInt16 in [0o040555, 0o041755, 0o040775, 0o040757, 0o040600] {
            var entries = goodEntries()
            entries[1].mode = mode
            assertRefuses(entries, .mode("\(top)/Data/"))
        }
        var entries = goodEntries()
        entries[5].mode = 0o100600
        entries[1].mode = 0o040700
        XCTAssertNoThrow(try check(entries))
    }

    /// Names compare as bytes: a decomposed "é" isn't the catalog's precomposed one, though Swift calls them equal.
    func testNamesCompareAsBytes() throws {
        let composed = "\(top)/caf\u{e9}.bin", decomposed = "\(top)/cafe\u{301}.bin"
        XCTAssertEqual(composed, decomposed, "Swift's String equality")
        let data = Data([1, 2, 3])
        let entries = goodEntries()
        expected.append(DownloadFixtures.file(composed, content: data))
        var entry = ZipFixture.Entry.file(composed, data)
        entry.flags = 0x800
        XCTAssertNoThrow(try check(entries + [entry]))
        entry.name = decomposed
        XCTAssertThrowsError(try check(entries + [entry])) {
            guard case let .unexpected(name) = $0 as? ArchiveError else { return XCTFail("\($0)") }
            XCTAssertEqual(Array(name.utf8), Array(decomposed.utf8))
        }
    }
}
