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

    /// Whether nothing (not even a dangling link) is at this file URL any more; false for other URLs.
    static func isGone(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        var info = stat()
        return lstat(url.path, &info) != 0 && errno == ENOENT
    }

    /// This item's image, when it is a plain PNG file (`isPlainImageFile`).
    var plainImageFile: URL? { Self.isPlainImageFile(file) ? file : nil }
}
