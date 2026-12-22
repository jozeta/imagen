import Foundation

public extension HistoryItem {
    /// Whether `url` is a plain PNG file on disk: a file URL to a regular file (not a link, folder or app) named .png.
    /// history.json is untrusted, so Open, Share, Copy Image and Move to Trash act only on such a file.
    static func isPlainImageFile(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "png" else { return false }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return info.st_mode & S_IFMT == S_IFREG
    }

    /// The bytes of the regular file at `url`, opened once without following a link in its last part (folders on the
    /// way may be links, such as an output folder the user linked) and checked on that open file, so the file can't be
    /// swapped between the check and the read; nil for anything else or anything over `maxBytes`.
    static func readPlainFile(_ url: URL, maxBytes: Int64 = ImageLoader.defaultMaxBytes) -> Data? {
        guard url.isFileURL else { return nil }
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, Int64(info.st_size) <= maxBytes,
              let data = try? handle.read(upToCount: Int(maxBytes) + 1), Int64(data.count) <= maxBytes else { return nil }
        return data
    }

    /// Whether nothing (not even a dangling link) is at this file URL any more; false for other URLs.
    static func isGone(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        var info = stat()
        return lstat(url.path, &info) != 0 && errno == ENOENT
    }

    /// This item's image, when it is a plain PNG file (`isPlainImageFile`).
    var plainImageFile: URL? { Self.isPlainImageFile(file) ? file : nil }
}
