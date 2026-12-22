import Darwin
import Foundation
import XCTest
@testable import ImagenCore

/// Trees the unpacker removes (its temp folder, an older top folder) go even when a folder in them can't be written,
/// and a volume without `RENAME_SWAP` still gets the new folder in place.
extension UnpackerTests {
    func testAReadOnlyFolderInTheTempTreeIsStillRemoved() throws {
        try assertRefused(.unexpected("\(fixture.top)/locked"), extract: tampering { top in
            let locked = top.appendingPathComponent("locked", isDirectory: true)
            try FileManager.default.createDirectory(at: locked.appendingPathComponent("inner"),
                                                    withIntermediateDirectories: true)
            try Data([1]).write(to: locked.appendingPathComponent("inner/x"))
            XCTAssertEqual(chmod(locked.appendingPathComponent("inner").path, 0o555), 0)
            XCTAssertEqual(chmod(locked.path, 0o555), 0)
        })
    }

    func testAReadOnlyOlderTopFolderIsReplacedAndRemoved() throws {
        let old = topURL.appendingPathComponent("Old", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: old.appendingPathComponent("old.txt"))
        XCTAssertEqual(chmod(old.path, 0o555), 0)
        addTeardownBlock { [old] in _ = chmod(old.path, 0o755) }
        try unpack()
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(try folderContents(), [fixture.archive.installRelativePath, fixture.top].sorted())
    }

    /// Without a swap the older folder is parked beside it (`.imagen-old-*`), not in the temp folder, and removed only
    /// once the new one is in place.
    func testAVolumeWithoutSwapStillGetsTheNewFolder() throws {
        try FileManager.default.createDirectory(at: topURL, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: topURL.appendingPathComponent("old.txt"))
        var swaps = 0
        try Unpacker.unpack(zipURL, file: fixture.archive, into: folder, swap: { _, _ in
            swaps += 1
            errno = ENOTSUP
            return -1
        })
        XCTAssertEqual(swaps, 1)
        XCTAssertFalse(try folderContents().contains { $0.hasPrefix(".imagen-old-") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: topURL.appendingPathComponent("old.txt").path))
        let manifest = "\(fixture.top)/Manifest.json"
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(manifest)), fixture.contents[manifest])
        XCTAssertEqual(try folderContents(), [fixture.archive.installRelativePath, fixture.top].sorted())
    }

    func testASwapThatFailsOtherwiseLeavesTheOlderFolder() throws {
        try FileManager.default.createDirectory(at: topURL, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: topURL.appendingPathComponent("old.txt"))
        XCTAssertThrowsError(try Unpacker.unpack(zipURL, file: fixture.archive, into: folder, swap: { _, _ in
            errno = EIO
            return -1
        }))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: topURL.path), ["old.txt"])
        XCTAssertEqual(try folderContents(), [fixture.archive.installRelativePath, fixture.top].sorted())
    }
}
