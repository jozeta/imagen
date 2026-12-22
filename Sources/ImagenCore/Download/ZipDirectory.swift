import Foundation

/// One entry of a zip's central directory.
struct ZipEntry: Equatable, Sendable {
    var name: String
    var isDirectory: Bool
    /// The Unix mode (type and permissions) in the entry's external attributes, whatever host made it (unpackers
    /// apply one from any); nil when there is none. Checked, never applied: `ZipExtractor` writes fixed modes.
    var unixMode: UInt16?
    var uncompressedSize: Int64
    /// 0 stored, 8 deflated.
    var method: UInt16 = 0
    var crc: UInt32 = 0
    var compressedSize: Int64 = 0
    /// Where the entry's compressed bytes start in the archive (after its local header, name and extra field).
    var dataOffset = 0
}

/// Why a model archive was refused. The downloader reports every one as `DownloadError.badArchive(file:)`.
enum ArchiveError: Error, Equatable, Sendable {
    /// Not a zip this reader takes: truncated, zip64, encrypted, multi-disk, an unknown method, a name that isn't
    /// UTF-8, a local record that disagrees with the directory or one it doesn't list, a data descriptor, sizes that
    /// can't be the data, or an entry whose bytes don't inflate to exactly its size and CRC-32 (`ZipExtractor`).
    case unreadable
    /// A name that could leave its folder or isn't a plain relative path (the name).
    case unsafeName(String)
    /// A symbolic link, in the directory or in the unpacked tree (the name).
    case link(String)
    /// Permission bits a model has no use for (setuid, setgid, sticky, group or other write) or
    /// that would block removing it (a folder without owner rwx, a file without owner rw); the name.
    case mode(String)
    /// An entry the catalog doesn't list, or of a kind that isn't a file or folder (the name).
    case unexpected(String)
    /// A file the catalog lists is not in the archive (the path).
    case missing(String)
    /// A file's size, or the total, differs from the catalog's (the path, or "total").
    case sizeMismatch(String)
    /// An unpacked file's SHA-256 differs from the catalog's (the path).
    case hashMismatch(String)
}

/// A small reader for a zip's central directory and local records: enough to check what an archive holds before
/// `ZipExtractor` writes it. The local records must be exactly the directory's: back to back from the first byte to the
/// directory, each with the directory's name, method, CRC and sizes, and the directory must end at the end record. It
/// takes only the plain format: no zip64, no encryption, no data descriptors, one disk, no archive comment, stored or
/// deflated entries.
enum ZipDirectory {
    private static let endSignature: UInt32 = 0x0605_4b50
    private static let zip64LocatorSignature: UInt32 = 0x0706_4b50
    private static let centralSignature: UInt32 = 0x0201_4b50
    private static let localSignature: UInt32 = 0x0403_4b50
    private static let endRecordSize = 22
    /// Deflate's largest possible expansion is about 1032:1; a deflated entry claiming more is refused.
    private static let maxDeflateRatio: Int64 = 1032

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
        var records: [Range<Int>] = []
        for _ in 0..<end.total {
            let (entry, record) = try readEntry(&cursor, reader: reader, directoryOffset: end.directoryOffset)
            entries.append(entry)
            records.append(record)
        }
        guard cursor.isAtEnd else { throw ArchiveError.unreadable }
        try requireRecordsCover(records, upTo: end.directoryOffset)
        return entries
    }

    /// The local records, in file order, fill `0..<directoryOffset` exactly: no record the directory doesn't list
    /// (another unpacker would unpack it), no gap, no overlap.
    private static func requireRecordsCover(_ records: [Range<Int>], upTo directoryOffset: Int) throws {
        var next = 0
        for record in records.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            guard record.lowerBound == next else { throw ArchiveError.unreadable }
            next = record.upperBound
        }
        guard next == directoryOffset else { throw ArchiveError.unreadable }
    }

    // MARK: - Checking

    /// Every name relative and plain, under `top/`; only regular files and folders; the regular entries exactly the
    /// catalog's `expected` files at their sizes; folders only as parents of those files; the total size theirs.
    /// Names compare as UTF-8 bytes, never by Swift's `String` equality, which takes "é" and "e\u{301}" as equal.
    static func validate(_ entries: [ZipEntry], expected: [ModelFile], top: String) throws {
        let sizes = Dictionary(expected.map { (bytes($0.path), $0.size) }, uniquingKeysWith: { first, _ in first })
        let parents = Set(expected.flatMap { parentFolders(of: $0.path) }.map(bytes))
        let prefix = bytes(top + "/")
        var seen = Set<[UInt8]>()
        var total: Int64 = 0
        for entry in entries {
            let name = bytes(entry.name)
            try requireSafeName(entry.name)
            guard name.starts(with: prefix) else { throw ArchiveError.unexpected(entry.name) }
            try requirePlainKind(entry)
            total += entry.uncompressedSize
            if entry.isDirectory {
                guard parents.contains(Array(name.dropLast())), entry.uncompressedSize == 0 else {
                    throw ArchiveError.unexpected(entry.name)
                }
                continue
            }
            guard let size = sizes[name], seen.insert(name).inserted else {
                throw ArchiveError.unexpected(entry.name)
            }
            guard entry.uncompressedSize == size else { throw ArchiveError.sizeMismatch(entry.name) }
        }
        if let missing = expected.first(where: { !seen.contains(bytes($0.path)) }) {
            throw ArchiveError.missing(missing.path)
        }
        guard total == expected.reduce(0, { $0 + $1.size }) else { throw ArchiveError.sizeMismatch("total") }
    }

    private static func bytes(_ name: String) -> [UInt8] { Array(name.utf8) }

    /// "a/b/c" → ["a", "a/b"].
    private static func parentFolders(of path: String) -> [String] {
        let parts = path.split(separator: "/")
        return (1..<max(parts.count, 1)).map { parts[..<$0].joined(separator: "/") }
    }

    /// Relative, no `\`, no control characters, no empty, `.` or `..` component (a folder's one trailing slash aside).
    private static func requireSafeName(_ name: String) throws {
        // Bytes, not Characters: a combining mark after "/" or "\\" makes one Character of it, which a Character split
        // or `contains` would miss, while the file system still sees the separator.
        let bytes = Array(name.utf8)
        var parts = bytes.split(separator: 0x2F, omittingEmptySubsequences: false)
        if bytes.last == 0x2F { parts.removeLast() }
        guard !bytes.isEmpty, bytes.first != 0x2F, !bytes.contains(0x5C),
              !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }),
              parts.allSatisfy({ !$0.isEmpty && !$0.elementsEqual([0x2E]) && !$0.elementsEqual([0x2E, 0x2E]) }) else {
            throw ArchiveError.unsafeName(name)
        }
    }

    /// A symbolic link is `.link`; any type but a regular file or a folder, or a mode that disagrees with the name's
    /// trailing slash, is `.unexpected`; unsafe permission bits are `.mode`.
    private static func requirePlainKind(_ entry: ZipEntry) throws {
        guard let mode = entry.unixMode else { return }
        switch mode & 0o170000 {
        case 0o120000: throw ArchiveError.link(entry.name)
        case 0o100000 where !entry.isDirectory, 0o040000 where entry.isDirectory: break
        default: throw ArchiveError.unexpected(entry.name)
        }
        let owner: UInt16 = entry.isDirectory ? 0o700 : 0o600
        guard mode & 0o7022 == 0, mode & owner == owner else { throw ArchiveError.mode(entry.name) }
    }

    // MARK: - Reading

    private struct End {
        let total: Int
        let directorySize: Int
        let directoryOffset: Int
    }

    /// The end-of-central-directory record, which must be the file's last 22 bytes: a zip comment is refused, since one
    /// could hold a second end record that another reader might take instead. The pinned zip has none. The directory
    /// must end exactly where the end record starts.
    private static func findEnd(_ reader: Reader) throws -> End {
        let recordOffset = reader.size - endRecordSize
        guard recordOffset >= 0 else { throw ArchiveError.unreadable }
        var cursor = Cursor(try reader.read(at: recordOffset, count: endRecordSize))
        let signature = cursor.u32()
        let disk = cursor.u16(), directoryDisk = cursor.u16()
        let onDisk = cursor.u16(), total = cursor.u16()
        let size = cursor.u32(), offset = cursor.u32(), commentSize = cursor.u16()
        guard signature == endSignature, commentSize == 0, disk == 0, directoryDisk == 0, onDisk == total,
              total != 0xFFFF, size != 0xFFFF_FFFF, offset != 0xFFFF_FFFF,
              try !hasZip64Locator(reader, before: recordOffset), Int(offset) + Int(size) == recordOffset else {
            throw ArchiveError.unreadable
        }
        return End(total: Int(total), directorySize: Int(size), directoryOffset: Int(offset))
    }

    private static func hasZip64Locator(_ reader: Reader, before recordOffset: Int) throws -> Bool {
        guard recordOffset >= 20 else { return false }
        var cursor = Cursor(try reader.read(at: recordOffset - 20, count: 4))
        return cursor.u32() == zip64LocatorSignature
    }

    /// One directory entry, and the bytes its local record (header, name, extra field, data) spans.
    private static func readEntry(_ cursor: inout Cursor, reader: Reader,
                                  directoryOffset: Int) throws -> (ZipEntry, Range<Int>) {
        guard cursor.remaining >= 46, cursor.u32() == centralSignature else { throw ArchiveError.unreadable }
        _ = cursor.u16()   // made by: the mode below is read whatever the host, as unpackers apply it
        _ = cursor.u16()   // version needed
        let flags = cursor.u16(), method = cursor.u16()
        _ = cursor.u32()   // time and date
        let sizes = Sizes(crc: cursor.u32(), compressed: cursor.u32(), uncompressed: cursor.u32())
        let nameSize = Int(cursor.u16()), extraSize = Int(cursor.u16()), commentSize = Int(cursor.u16())
        let disk = cursor.u16()
        _ = cursor.u16()   // internal attributes
        let external = cursor.u32(), localOffset = cursor.u32()
        guard cursor.remaining >= nameSize + extraSize + commentSize else { throw ArchiveError.unreadable }
        let nameBytes = cursor.bytes(nameSize)
        try requirePlainExtra(cursor.bytes(extraSize))
        _ = cursor.bytes(commentSize)

        // Encrypted (bits 0 and 6, or 13: a masked header), a data descriptor (bit 3), zip64 sizes, another disk, a
        // method other than stored or deflated, sizes that can't be the data.
        guard flags & 0x2049 == 0, disk == 0, [0, 8].contains(method), sizes.compressed != 0xFFFF_FFFF,
              sizes.uncompressed != 0xFFFF_FFFF, Int(localOffset) < directoryOffset,
              sizes.plausible(method: method, maxRatio: maxDeflateRatio),
              let name = decodeName(nameBytes, flags: flags) else {
            throw ArchiveError.unreadable
        }
        let header = Header(flags: flags & 0x2849, method: method, sizes: sizes)
        let record = try localRecord(reader, offset: Int(localOffset), name: nameBytes, header: header)
        let mode = UInt16(truncatingIfNeeded: external >> 16)
        let entry = ZipEntry(name: name, isDirectory: name.hasSuffix("/"), unixMode: mode == 0 ? nil : mode,
                             uncompressedSize: Int64(sizes.uncompressed), method: method, crc: sizes.crc,
                             compressedSize: Int64(sizes.compressed),
                             dataOffset: record.upperBound - Int(sizes.compressed))
        return (entry, record)
    }

    /// What an entry's two headers must agree on: the flags that matter (encryption, data descriptor, UTF-8), the method,
    /// the CRC-32 and the sizes.
    private struct Header: Equatable {
        let flags: UInt16
        let method: UInt16
        let sizes: Sizes
    }

    /// An entry's CRC-32 and sizes, as both its headers must give them.
    private struct Sizes: Equatable {
        let crc: UInt32
        let compressed: UInt32
        let uncompressed: UInt32

        /// Stored: the same; deflated: no more than deflate can expand to.
        func plausible(method: UInt16, maxRatio: Int64) -> Bool {
            method == 0 ? compressed == uncompressed : Int64(uncompressed) <= Int64(compressed) * maxRatio
        }
    }

    /// Plain ASCII, or UTF-8 when the entry says so (bit 11); other bytes could be read as CP437 by another tool.
    private static func decodeName(_ bytes: Data, flags: UInt16) -> String? {
        guard flags & 0x800 != 0 || bytes.allSatisfy({ $0 < 0x80 }) else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    /// The extra fields the pinned zip carries: Info-ZIP's extended timestamp (0x5455) and Unix ids (0x7875). Anything
    /// else (zip64 sizes, a Unicode path another unpacker would use instead of the name, …) refuses the archive.
    static let allowedExtraFields: Set<UInt16> = [0x5455, 0x7875]

    /// Well-formed extra fields, each of an allowed kind.
    private static func requirePlainExtra(_ extra: Data) throws {
        var cursor = Cursor(extra)
        while !cursor.isAtEnd {
            guard cursor.remaining >= 4 else { throw ArchiveError.unreadable }
            let id = cursor.u16(), size = Int(cursor.u16())
            guard allowedExtraFields.contains(id), cursor.remaining >= size else { throw ArchiveError.unreadable }
            _ = cursor.bytes(size)
        }
    }

    /// The local record must name the same file with the same flags, method, CRC and sizes; returns the
    /// bytes it spans.
    private static func localRecord(_ reader: Reader, offset: Int, name: Data, header: Header) throws -> Range<Int> {
        var cursor = Cursor(try reader.read(at: offset, count: 30 + name.count))
        guard cursor.u32() == localSignature else { throw ArchiveError.unreadable }
        _ = cursor.u16()   // version needed
        let localFlags = cursor.u16(), localMethod = cursor.u16()
        _ = cursor.u32()   // time and date
        let localSizes = Sizes(crc: cursor.u32(), compressed: cursor.u32(), uncompressed: cursor.u32())
        let nameSize = Int(cursor.u16()), extraSize = Int(cursor.u16())
        guard Header(flags: localFlags & 0x2849, method: localMethod, sizes: localSizes) == header,
              nameSize == name.count, cursor.bytes(nameSize) == name else {
            throw ArchiveError.unreadable
        }
        try requirePlainExtra(try reader.read(at: offset + 30 + nameSize, count: extraSize))
        return offset..<(offset + 30 + nameSize + extraSize + Int(header.sizes.compressed))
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
        private var position = 0

        init(_ data: Data) {
            self.data = data.startIndex == 0 ? data : Data(data)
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
