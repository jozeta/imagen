import Foundation

/// One entry of a zip's central directory.
struct ZipEntry: Equatable, Sendable {
    var name: String
    var isDirectory: Bool
    /// The Unix mode (type and permissions) when the entry was made on a Unix host; nil otherwise.
    var unixMode: UInt16?
    var uncompressedSize: Int64
}

/// Why a model archive was refused. The downloader reports every one as `DownloadError.badArchive(file:)`.
enum ArchiveError: Error, Equatable, Sendable {
    /// Not a zip this reader takes: truncated, zip64, encrypted, multi-disk, an unknown method, a name that isn't
    /// UTF-8, a local header that disagrees with the directory, or `ditto` failed on it.
    case unreadable
    /// A name that could leave its folder or isn't a plain relative path (the name).
    case unsafeName(String)
    /// A symbolic link, in the directory or in the unpacked tree (the name).
    case link(String)
    /// An entry the catalog doesn't list, or of a kind that isn't a file or folder (the name).
    case unexpected(String)
    /// A file the catalog lists is not in the archive (the path).
    case missing(String)
    /// A file's size, or the total, differs from the catalog's (the path, or "total").
    case sizeMismatch(String)
    /// An unpacked file's SHA-256 differs from the catalog's (the path).
    case hashMismatch(String)
}

/// A small reader for a zip's central directory: enough to check what an archive holds before `ditto` unpacks it.
/// It takes only the plain format: no zip64, no encryption, one disk, stored or deflated entries.
enum ZipDirectory {
    private static let endSignature: UInt32 = 0x0605_4b50
    private static let zip64LocatorSignature: UInt32 = 0x0706_4b50
    private static let centralSignature: UInt32 = 0x0201_4b50
    private static let localSignature: UInt32 = 0x0403_4b50
    private static let endRecordSize = 22
    private static let maxCommentSize = 0xFFFF

    /// The entries of the zip at `url`, in directory order. Throws `ArchiveError.unreadable` for anything outside the
    /// plain format and `.unexpected("<n> entries")` for more than `maxEntries`.
    static func entries(of url: URL, maxEntries: Int = 64) throws -> [ZipEntry] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw ArchiveError.unreadable }
        defer { try? handle.close() }
        let reader = Reader(handle: handle)
        let end = try findEnd(reader)
        guard end.total <= maxEntries else { throw ArchiveError.unexpected("\(end.total) entries") }
        let directory = try reader.read(at: end.directoryOffset, count: end.directorySize)
        var cursor = Cursor(directory)
        var entries: [ZipEntry] = []
        for _ in 0..<end.total {
            entries.append(try readEntry(&cursor, reader: reader, directoryOffset: end.directoryOffset))
        }
        guard cursor.isAtEnd else { throw ArchiveError.unreadable }
        return entries
    }

    // MARK: - Checking

    /// Every name relative and plain, under `top/`; only regular files and folders; the regular entries exactly the
    /// catalog's `expected` files at their sizes; folders only as parents of those files; the total size theirs.
    static func validate(_ entries: [ZipEntry], expected: [ModelFile], top: String) throws {
        let sizes = Dictionary(expected.map { ($0.path, $0.size) }, uniquingKeysWith: { first, _ in first })
        let parents = Set(expected.flatMap { parentFolders(of: $0.path) })
        var seen = Set<String>()
        var total: Int64 = 0
        for entry in entries {
            try requireSafeName(entry.name)
            guard entry.name.hasPrefix(top + "/") else { throw ArchiveError.unexpected(entry.name) }
            try requirePlainKind(entry)
            total += entry.uncompressedSize
            if entry.isDirectory {
                let folder = String(entry.name.dropLast())
                guard parents.contains(folder), entry.uncompressedSize == 0 else {
                    throw ArchiveError.unexpected(entry.name)
                }
                continue
            }
            guard let size = sizes[entry.name], seen.insert(entry.name).inserted else {
                throw ArchiveError.unexpected(entry.name)
            }
            guard entry.uncompressedSize == size else { throw ArchiveError.sizeMismatch(entry.name) }
        }
        if let missing = expected.first(where: { !seen.contains($0.path) }) { throw ArchiveError.missing(missing.path) }
        guard total == expected.reduce(0, { $0 + $1.size }) else { throw ArchiveError.sizeMismatch("total") }
    }

    /// "a/b/c" → ["a", "a/b"].
    private static func parentFolders(of path: String) -> [String] {
        let parts = path.split(separator: "/")
        return (1..<max(parts.count, 1)).map { parts[..<$0].joined(separator: "/") }
    }

    /// Relative, no `\`, no control characters, no empty, `.` or `..` component (a folder's one trailing slash aside).
    private static func requireSafeName(_ name: String) throws {
        var parts = name.split(separator: "/", omittingEmptySubsequences: false)
        if name.hasSuffix("/") { parts.removeLast() }
        guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("\\"),
              !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ArchiveError.unsafeName(name)
        }
    }

    /// A symbolic link is `.link`; any type but a regular file or a folder, or a mode that disagrees with the name's
    /// trailing slash, is `.unexpected`.
    private static func requirePlainKind(_ entry: ZipEntry) throws {
        guard let mode = entry.unixMode else { return }
        switch mode & 0o170000 {
        case 0o120000: throw ArchiveError.link(entry.name)
        case 0o100000 where !entry.isDirectory, 0o040000 where entry.isDirectory: return
        default: throw ArchiveError.unexpected(entry.name)
        }
    }

    // MARK: - Reading

    private struct End {
        let total: Int
        let directorySize: Int
        let directoryOffset: Int
    }

    /// The end-of-central-directory record: searched for in the last 64 KiB + 22 bytes, where its comment ends the file.
    private static func findEnd(_ reader: Reader) throws -> End {
        let fileSize = reader.size
        guard fileSize >= endRecordSize else { throw ArchiveError.unreadable }
        let tailStart = max(0, fileSize - endRecordSize - maxCommentSize)
        let tail = try reader.read(at: tailStart, count: fileSize - tailStart)
        var position = tail.count - endRecordSize
        while position >= 0 {
            var cursor = Cursor(tail, at: position)
            if cursor.u32() == endSignature {
                let disk = cursor.u16(), directoryDisk = cursor.u16()
                let onDisk = cursor.u16(), total = cursor.u16()
                let size = cursor.u32(), offset = cursor.u32(), commentSize = cursor.u16()
                if position + endRecordSize + Int(commentSize) == tail.count {
                    let recordOffset = tailStart + position
                    guard disk == 0, directoryDisk == 0, onDisk == total, total != 0xFFFF, size != 0xFFFF_FFFF,
                          offset != 0xFFFF_FFFF, try !hasZip64Locator(reader, before: recordOffset),
                          Int(offset) + Int(size) <= recordOffset else {
                        throw ArchiveError.unreadable
                    }
                    return End(total: Int(total), directorySize: Int(size), directoryOffset: Int(offset))
                }
            }
            position -= 1
        }
        throw ArchiveError.unreadable
    }

    private static func hasZip64Locator(_ reader: Reader, before recordOffset: Int) throws -> Bool {
        guard recordOffset >= 20 else { return false }
        var cursor = Cursor(try reader.read(at: recordOffset - 20, count: 4))
        return cursor.u32() == zip64LocatorSignature
    }

    private static func readEntry(_ cursor: inout Cursor, reader: Reader, directoryOffset: Int) throws -> ZipEntry {
        guard cursor.remaining >= 46, cursor.u32() == centralSignature else { throw ArchiveError.unreadable }
        let madeBy = cursor.u16()
        _ = cursor.u16()   // version needed
        let flags = cursor.u16(), method = cursor.u16()
        _ = cursor.u32()   // time and date
        _ = cursor.u32()   // CRC-32
        let compressed = cursor.u32(), uncompressed = cursor.u32()
        let nameSize = Int(cursor.u16()), extraSize = Int(cursor.u16()), commentSize = Int(cursor.u16())
        let disk = cursor.u16()
        _ = cursor.u16()   // internal attributes
        let external = cursor.u32(), localOffset = cursor.u32()
        guard cursor.remaining >= nameSize + extraSize + commentSize else { throw ArchiveError.unreadable }
        let nameBytes = cursor.bytes(nameSize)
        try requirePlainExtra(cursor.bytes(extraSize))
        _ = cursor.bytes(commentSize)

        // Encrypted (bits 0 and 6), zip64 sizes, another disk, a method other than stored or deflated.
        guard flags & 0x41 == 0, disk == 0, [0, 8].contains(method), compressed != 0xFFFF_FFFF,
              uncompressed != 0xFFFF_FFFF, Int(localOffset) < directoryOffset,
              let name = decodeName(nameBytes, flags: flags) else {
            throw ArchiveError.unreadable
        }
        try requireMatchingLocalHeader(reader, offset: Int(localOffset), name: nameBytes, flags: flags, method: method)
        let mode = madeBy >> 8 == 3 ? UInt16(truncatingIfNeeded: external >> 16) : 0
        return ZipEntry(name: name, isDirectory: name.hasSuffix("/"), unixMode: mode == 0 ? nil : mode,
                        uncompressedSize: Int64(uncompressed))
    }

    /// Plain ASCII, or UTF-8 when the entry says so (bit 11); other bytes could be read as CP437 by another tool.
    private static func decodeName(_ bytes: Data, flags: UInt16) -> String? {
        guard flags & 0x800 != 0 || bytes.allSatisfy({ $0 < 0x80 }) else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    /// Well-formed extra fields, none of them zip64's (ID 1).
    private static func requirePlainExtra(_ extra: Data) throws {
        var cursor = Cursor(extra)
        while !cursor.isAtEnd {
            guard cursor.remaining >= 4 else { throw ArchiveError.unreadable }
            let id = cursor.u16(), size = Int(cursor.u16())
            guard id != 1, cursor.remaining >= size else { throw ArchiveError.unreadable }
            _ = cursor.bytes(size)
        }
    }

    /// The local header an unpacker reads must name the same file, with the same flags' encryption and method.
    private static func requireMatchingLocalHeader(_ reader: Reader, offset: Int, name: Data, flags: UInt16,
                                                   method: UInt16) throws {
        var cursor = Cursor(try reader.read(at: offset, count: 30 + name.count))
        guard cursor.u32() == localSignature else { throw ArchiveError.unreadable }
        _ = cursor.u16()   // version needed
        let localFlags = cursor.u16(), localMethod = cursor.u16()
        _ = cursor.bytes(16)   // time, date, CRC-32, sizes
        let nameSize = Int(cursor.u16())
        _ = cursor.u16()   // extra size
        guard localFlags & 0x41 == flags & 0x41, localMethod == method, nameSize == name.count,
              cursor.bytes(nameSize) == name else {
            throw ArchiveError.unreadable
        }
    }

    // MARK: - Bytes

    private struct Reader {
        let handle: FileHandle
        let size: Int

        init(handle: FileHandle) {
            self.handle = handle
            size = Int((try? handle.seekToEnd()) ?? 0)
        }

        /// Exactly `count` bytes at `offset`, or `.unreadable`.
        func read(at offset: Int, count: Int) throws -> Data {
            guard offset >= 0, count >= 0, offset + count <= size else { throw ArchiveError.unreadable }
            do {
                try handle.seek(toOffset: UInt64(offset))
                let data = try handle.read(upToCount: count) ?? Data()
                guard data.count == count else { throw ArchiveError.unreadable }
                return data
            } catch {
                throw ArchiveError.unreadable
            }
        }
    }

    /// Little-endian reads over bytes whose length the caller has checked.
    private struct Cursor {
        private let data: Data
        private var position: Int

        init(_ data: Data, at position: Int = 0) {
            self.data = data.startIndex == 0 ? data : Data(data)
            self.position = position
        }

        var remaining: Int { data.count - position }
        var isAtEnd: Bool { position >= data.count }

        mutating func u16() -> UInt16 {
            UInt16(truncatingIfNeeded: integer(2))
        }

        mutating func u32() -> UInt32 {
            UInt32(truncatingIfNeeded: integer(4))
        }

        mutating func bytes(_ count: Int) -> Data {
            let end = min(position + count, data.count)
            defer { position = end }
            return data.subdata(in: position..<end)
        }

        private mutating func integer(_ size: Int) -> UInt64 {
            var value: UInt64 = 0
            for (index, byte) in bytes(size).enumerated() { value |= UInt64(byte) << (8 * index) }
            return value
        }
    }
}
