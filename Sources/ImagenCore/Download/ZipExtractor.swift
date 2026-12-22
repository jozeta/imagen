import Darwin
import Foundation
import zlib

/// Writes a zip's entries, as `ZipDirectory` listed and checked them, under a folder: the app's own unpacker (no
/// `ditto`, no other tool), so exactly the listed entries are written and nothing else in the archive is read.
///
/// For each entry it reads exactly its compressed bytes at its data offset. Stored bytes are copied; deflated ones are
/// inflated (raw deflate, zlib) in chunks, and the stream must end exactly at the last compressed byte.
/// Either way the result must be exactly the entry's size, with its CRC-32. Files are created with `O_CREAT | O_EXCL |
/// O_NOFOLLOW` (never over a file, never through a link) at 0644, folders at 0755, each parent opened with
/// `O_NOFOLLOW` from the destination down; the zip's own modes are never applied. A write error (a full disk) is passed
/// on as it is; anything wrong with the bytes is `ArchiveError.unreadable`. Cancellation is checked between chunks.
enum ZipExtractor {
    /// Writes a chunk to a file descriptor; tests stand in for it.
    typealias Write = (Int32, UnsafeRawBufferPointer) throws -> Void

    static let chunkSize = 1 << 20

    static func extract(_ entries: [ZipEntry], from archive: URL, into destination: URL,
                        write: Write = ZipExtractor.writeAll) throws {
        guard let handle = try? FileHandle(forReadingFrom: archive) else { throw ArchiveError.unreadable }
        defer { try? handle.close() }
        let root = open(destination.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard root >= 0 else { throw POSIXError.current }
        defer { close(root) }
        for entry in entries {
            try checkCancellation()
            var parts = entry.name.split(separator: "/").map(String.init)
            if entry.isDirectory {
                close(try openFolders(parts, from: root))
                continue
            }
            guard let file = parts.popLast() else { throw ArchiveError.unsafeName(entry.name) }
            let parent = try openFolders(parts, from: root)
            defer { close(parent) }
            let descriptor = openat(parent, file, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
            guard descriptor >= 0 else { throw POSIXError.current }
            defer { close(descriptor) }
            guard fchmod(descriptor, 0o644) == 0 else { throw POSIXError.current }
            try copy(entry, from: handle) { try write(descriptor, $0) }
        }
    }

    /// Writes all of `bytes`, retrying short writes and interruptions.
    static func writeAll(_ descriptor: Int32, _ bytes: UnsafeRawBufferPointer) throws {
        var offset = 0
        while offset < bytes.count {
            let written = Darwin.write(descriptor, bytes.baseAddress! + offset, bytes.count - offset)
            if written < 0 {
                if errno == EINTR { continue }
                throw POSIXError.current
            }
            offset += written
        }
    }

    // MARK: - Folders

    /// Opens (creating at 0755 where missing) each folder of `parts` below `root`, never following a link; returns
    /// the last one's descriptor (a duplicate of `root` for none), which the caller closes.
    private static func openFolders(_ parts: [String], from root: Int32) throws -> Int32 {
        var current = dup(root)
        guard current >= 0 else { throw POSIXError.current }
        for part in parts {
            if mkdirat(current, part, 0o755) != 0, errno != EEXIST {
                let error = POSIXError.current
                close(current)
                throw error
            }
            let next = openat(current, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let error = POSIXError.current
            close(current)
            guard next >= 0 else { throw error }
            guard fchmod(next, 0o755) == 0 else {
                let error = POSIXError.current
                close(next)
                throw error
            }
            current = next
        }
        return current
    }

    // MARK: - Bytes

    /// Reads the entry's compressed bytes in chunks and hands its uncompressed bytes to `output`, checking the stream
    /// ends exactly at the last compressed byte, the size and the CRC-32.
    private static func copy(_ entry: ZipEntry, from handle: FileHandle,
                             output: (UnsafeRawBufferPointer) throws -> Void) throws {
        let inflater = entry.method == 8 ? try Inflater() : nil
        var produced: Int64 = 0
        var crc = zlib.crc32(0, nil, 0)
        let emit: (UnsafeRawBufferPointer) throws -> Void = { bytes in
            guard !bytes.isEmpty else { return }
            produced += Int64(bytes.count)
            guard produced <= entry.uncompressedSize else { throw ArchiveError.unreadable }
            crc = zlib.crc32(crc, bytes.bindMemory(to: Bytef.self).baseAddress, uInt(bytes.count))
            try output(bytes)
        }
        var remaining = entry.compressedSize
        do {
            try handle.seek(toOffset: UInt64(entry.dataOffset))
        } catch {
            throw ArchiveError.unreadable
        }
        while remaining > 0 {
            try checkCancellation()
            let count = Int(min(Int64(chunkSize), remaining))
            guard let chunk = try? handle.read(upToCount: count), chunk.count == count else {
                throw ArchiveError.unreadable
            }
            remaining -= Int64(count)
            if let inflater {
                try inflater.feed(chunk, isLast: remaining == 0, output: emit)
            } else {
                try chunk.withUnsafeBytes(emit)
            }
        }
        if let inflater, !inflater.finished { throw ArchiveError.unreadable }
        if inflater == nil, entry.method == 8 { throw ArchiveError.unreadable }
        guard produced == entry.uncompressedSize, UInt32(crc) == entry.crc else { throw ArchiveError.unreadable }
    }

    private static func checkCancellation() throws {
        if Task.isCancelled { throw DownloadError.cancelled }
    }

    /// Raw deflate through zlib's `inflate` (window bits −15). The stream must end with the last chunk's last byte: an
    /// end before it (bytes after the stream) or none at all (a stream cut short) is `.unreadable`. Apple's Compression
    /// isn't used here: it reports trailing bytes as consumed, so it can't tell where the stream ended.
    private final class Inflater {
        private var stream = z_stream()
        private(set) var finished = false
        private var buffer = [UInt8](repeating: 0, count: ZipExtractor.chunkSize)

        init() throws {
            guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw ArchiveError.unreadable
            }
        }

        deinit {
            inflateEnd(&stream)
        }

        func feed(_ chunk: Data, isLast: Bool, output: (UnsafeRawBufferPointer) throws -> Void) throws {
            guard !finished else { throw ArchiveError.unreadable }   // bytes after the stream's end
            var input = chunk
            try input.withUnsafeMutableBytes { bytes in
                stream.next_in = bytes.bindMemory(to: Bytef.self).baseAddress
                stream.avail_in = uInt(bytes.count)
                while true {
                    let before = stream.avail_in
                    let (status, produced) = try buffer.withUnsafeMutableBytes { out -> (Int32, Int) in
                        stream.next_out = out.bindMemory(to: Bytef.self).baseAddress
                        stream.avail_out = uInt(out.count)
                        let status = inflate(&stream, Z_NO_FLUSH)
                        let produced = out.count - Int(stream.avail_out)
                        try output(UnsafeRawBufferPointer(rebasing: out[..<produced]))
                        return (status, produced)
                    }
                    switch status {
                    case Z_STREAM_END:
                        finished = true
                        // The stream ended: no compressed byte may be left after it, in this chunk or a later one.
                        guard stream.avail_in == 0, isLast else { throw ArchiveError.unreadable }
                        return
                    case Z_OK, Z_BUF_ERROR:
                        if stream.avail_in == 0, produced < buffer.count {
                            // All input taken and output to spare: fine mid-entry; a last chunk had to end the stream.
                            if isLast { throw ArchiveError.unreadable }
                            return
                        }
                        // No progress at all would loop forever.
                        if produced == 0, stream.avail_in == before { throw ArchiveError.unreadable }
                    default:
                        throw ArchiveError.unreadable
                    }
                }
            }
        }
    }
}

extension POSIXError {
    /// The error `errno` holds now.
    static var current: POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
