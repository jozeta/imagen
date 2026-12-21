import Darwin
import Foundation

/// Unpacks a downloaded model zip whose own SHA-256 already matched, treating what is inside as untrusted:
///
/// 1. the central directory is checked (`ZipDirectory`) before anything is written;
/// 2. `/usr/bin/ditto` unpacks it into a new `.imagen-unpack-<UUID>` folder inside the component's folder (same volume),
///    run with a fixed argument list and no shell;
/// 3. the unpacked tree is walked without following links: only regular files and folders, exactly the expected ones;
/// 4. every inner file's size and SHA-256 must match the catalog;
/// 5. the top folder moves into place by `rename`, or `renamex_np(RENAME_SWAP)` over an older one, which is then removed;
///    a volume without the swap (exFAT, SMB) gets the older one moved into the temporary folder first, then the new one
///    renamed into place.
///
/// The temporary folder is removed on every path, and ones left by a crash are removed first; before a tree is removed
/// its real folders (never links) get owner rwx back, so a folder a zip made read-only can't block that. Nothing is
/// written outside the component's folder.
enum Unpacker {
    static let tempPrefix = ".imagen-unpack-"

    /// Unpacks `archive` (the catalog's `file`, which lists what it holds) into `folder`, the component's folder.
    /// Throws `ArchiveError` for anything wrong with the archive and `DownloadError.cancelled` when the task is
    /// cancelled between steps.
    static func unpack(_ archive: URL, file: ModelFile, into folder: URL,
                       ditto: (URL, URL) throws -> Void = Unpacker.runDitto,
                       swap: (String, String) -> Int32 = { renamex_np($0, $1, UInt32(RENAME_SWAP)) }) throws {
        guard let inner = file.unpack, let top = file.unpackTopFolder else { throw ArchiveError.unexpected(file.path) }
        removeStaleTempFolders(in: folder)
        try checkCancellation()
        try ZipDirectory.validate(try ZipDirectory.entries(of: archive), expected: inner, top: top)
        try checkCancellation()

        let temp = folder.appendingPathComponent(tempPrefix + UUID().uuidString, isDirectory: true)
        // Not an archive problem when it fails (a full disk, a folder that can't be written): passed on as it is.
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { removeTree(temp) }
        do {
            try ditto(archive, temp)
        } catch let error as ArchiveError {
            throw error
        } catch {
            throw ArchiveError.unreadable
        }
        try checkCancellation()
        try requireExactTree(temp, expected: inner)
        try checkCancellation()
        try requireHashes(temp, expected: inner)
        try checkCancellation()
        try moveIntoPlace(temp.appendingPathComponent(top, isDirectory: true),
                          to: folder.appendingPathComponent(top, isDirectory: true), temp: temp, swap: swap)
    }

    /// The arguments `runDitto` passes: extract a PKZip archive, without resource forks, extended attributes,
    /// quarantine or ACLs.
    static func dittoArguments(zip: URL, destination: URL) -> [String] {
        ["-x", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", zip.path, destination.path]
    }

    /// Runs `/usr/bin/ditto` directly (no shell), with only a fixed `PATH` in its environment and its output discarded.
    /// A non-zero exit is `ArchiveError.unreadable`, or `POSIXError(.ENOSPC)` when the destination's volume has less
    /// free space left than the archive's size (ditto doesn't say why it failed).
    static func runDitto(_ zip: URL, _ destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = dittoArguments(zip: zip, destination: destination)
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw ArchiveError.unreadable
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let free = (try? destination.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage
            let size = (try? FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? NSNumber)?.int64Value
            if let free, let size, free < size { throw POSIXError(.ENOSPC) }
            throw ArchiveError.unreadable
        }
    }

    // MARK: - Steps

    private static func checkCancellation() throws {
        if Task.isCancelled { throw DownloadError.cancelled }
    }

    /// Removes `.imagen-unpack-*` left in `folder` by a run that crashed (a link among them is removed, not followed).
    private static func removeStaleTempFolders(in folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(tempPrefix) {
            removeTree(folder.appendingPathComponent(name))
        }
    }

    /// Removes `root` (a link itself, never what it points to) after giving every real folder in it owner rwx, walked
    /// with `lstat` so no link is followed.
    static func removeTree(_ root: URL) {
        var pending = [root]
        while let url = pending.popLast() {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
            if info.st_mode & 0o700 != 0o700 { _ = chmod(url.path, (info.st_mode & 0o7777) | 0o700) }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            pending.append(contentsOf: names.map { url.appendingPathComponent($0) })
        }
        try? FileManager.default.removeItem(at: root)
    }

    /// Walks `root` with `lstat`: a link anywhere is `.link`, anything but a regular file or folder, or a file or folder
    /// the catalog doesn't list, is `.unexpected`, and a listed file that isn't there is `.missing`. Paths are relative
    /// to `root`.
    private static func requireExactTree(_ root: URL, expected: [ModelFile]) throws {
        let files = Set(expected.map(\.path))
        let folders = Set(expected.flatMap { file -> [String] in
            let parts = file.path.split(separator: "/")
            return (1..<parts.count).map { parts[..<$0].joined(separator: "/") }
        })
        var found = Set<String>()
        var pending = [""]
        while let relative = pending.popLast() {
            let url = relative.isEmpty ? root : root.appendingPathComponent(relative)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
                throw ArchiveError.unreadable
            }
            for name in names {
                let path = relative.isEmpty ? name : "\(relative)/\(name)"
                switch try kind(of: root.appendingPathComponent(path)) {
                case .link: throw ArchiveError.link(path)
                case .directory where folders.contains(path): pending.append(path)
                case .file where files.contains(path): found.insert(path)
                default: throw ArchiveError.unexpected(path)
                }
            }
        }
        if let missing = expected.first(where: { !found.contains($0.path) }) { throw ArchiveError.missing(missing.path) }
    }

    private enum Kind { case file, directory, link, other }

    private static func kind(of url: URL) throws -> Kind {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw ArchiveError.unreadable }
        switch info.st_mode & S_IFMT {
        case S_IFREG: return .file
        case S_IFDIR: return .directory
        case S_IFLNK: return .link
        default: return .other
        }
    }

    /// Each inner file's size, then its SHA-256, against the catalog.
    private static func requireHashes(_ root: URL, expected: [ModelFile]) throws {
        for file in expected {
            let url = root.appendingPathComponent(file.path)
            guard ModelStore.regularFileSize(at: url) == file.size else { throw ArchiveError.sizeMismatch(file.path) }
            let digest: String
            do {
                digest = try ModelCheck.sha256(ofFileAt: url)
            } catch is CancellationError {
                throw DownloadError.cancelled
            } catch {
                throw ArchiveError.unreadable
            }
            guard digest == file.sha256 else { throw ArchiveError.hashMismatch(file.path) }
        }
    }

    /// Renames `source` to `destination`; when something is already there it is swapped out atomically (so the
    /// destination is never missing or half written) and then removed with `temp`, the folder `source` was in. Where
    /// the volume has no swap, the old one moves into `temp` first and the new one follows (a moment without either);
    /// if the second rename fails, the old one goes back.
    private static func moveIntoPlace(_ source: URL, to destination: URL, temp: URL,
                                      swap: (String, String) -> Int32) throws {
        var info = stat()
        guard lstat(destination.path, &info) == 0 else {
            guard rename(source.path, destination.path) == 0 else { throw ArchiveError.unreadable }
            return
        }
        if swap(source.path, destination.path) == 0 { return }
        guard errno == ENOTSUP || errno == EINVAL else { throw ArchiveError.unreadable }
        let old = temp.appendingPathComponent(".old-\(UUID().uuidString)")
        guard rename(destination.path, old.path) == 0 else { throw ArchiveError.unreadable }
        guard rename(source.path, destination.path) == 0 else {
            _ = rename(old.path, destination.path)
            throw ArchiveError.unreadable
        }
    }
}
