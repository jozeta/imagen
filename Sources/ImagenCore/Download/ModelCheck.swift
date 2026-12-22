import CryptoKit
import Foundation

/// Hashes model files already in place that have no matching verified stamp (a models folder adopted in Settings, a
/// marker from an earlier version, or a file changed since it was hashed) and stamps the ones that match the catalog.
///
/// A component whose files don't all match loses its marker, so it counts as not installed and is offered for download
/// again, the failed file counted in full (`ModelStore.recordFailed`); its files are never deleted here (a download
/// replaces only a file that fails its hash).
public enum ModelCheck {
    private static let chunk = 8 << 20

    /// Hashes `components` off the caller's executor. `progress` gets the fraction of their bytes hashed, ending at 1.
    /// Returns whether every component matched. Cancelling throws `CancellationError` and leaves the components not yet
    /// stamped as they were. `hash` returns a file's lowercase hex SHA-256, reporting bytes read as it goes (tests count
    /// calls through it).
    public static func run(_ components: [ModelComponent], in store: ModelStore,
                           hash: @escaping @Sendable (URL, _ read: @escaping @Sendable (Int64) -> Void) throws -> String
                               = { try sha256(ofFileAt: $0, read: $1) },
                           progress: @escaping @Sendable (Double) -> Void) async throws -> Bool {
        try Task.checkCancellation()
        let work = Task.detached(priority: .utility) {
            try check(components, in: store, hash: hash, progress: progress)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private static func check(_ components: [ModelComponent], in store: ModelStore,
                              hash: @Sendable (URL, @escaping @Sendable (Int64) -> Void) throws -> String,
                              progress: @escaping @Sendable (Double) -> Void) throws -> Bool {
        let pending = components.filter { store.state(of: $0) == .unchecked }
        let total = max(1, pending.flatMap(\.installedFiles).reduce(Int64(0)) { $0 + $1.size })
        let done = ByteCount()
        progress(0)
        var allMatched = true
        for component in pending {
            try Task.checkCancellation()
            // The stamp is taken before hashing: a file that changes meanwhile won't match it, so it is hashed again.
            let before = store.currentStamps(of: component)
            var matched = before != nil
            var failed: [String: ModelStore.Stamp] = [:]
            for file in component.installedFiles where matched {
                let digest = try hash(store.fileURL(file, of: component)) { bytes in
                    progress(min(1, Double(done.add(bytes)) / Double(total)))
                }
                try Task.checkCancellation()
                matched = digest == file.sha256
                if !matched, let stamp = before?[file.installRelativePath] { failed[file.installRelativePath] = stamp }
            }
            if matched, store.currentStamps(of: component) == before {
                try store.writeMarker(for: component, stamps: before)
            } else {
                allMatched = false
                if !matched {
                    try removeMarker(of: component, in: store)
                    if !failed.isEmpty { try store.recordFailed(failed, for: component) }
                }
            }
        }
        progress(1)
        return allMatched
    }

    private static func removeMarker(of component: ModelComponent, in store: ModelStore) throws {
        let marker = store.markerURL(of: component)
        guard (try? FileManager.default.attributesOfItem(atPath: marker.path)) != nil else { return }
        try FileManager.default.removeItem(at: marker)
    }

    /// The file's SHA-256 in lowercase hex, read in 8 MB chunks; `read` gets each chunk's byte count. Throws
    /// `CancellationError` if the calling task is cancelled.
    public static func sha256(ofFileAt url: URL, read: (Int64) -> Void = { _ in }) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: chunk), !data.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: data)
            read(Int64(data.count))
        }
        return hasher.finalize().hexString
    }
}

/// A running byte total shared with the hash's progress callback.
private final class ByteCount: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = 0

    func add(_ bytes: Int64) -> Int64 {
        lock.withLock {
            value += bytes
            return value
        }
    }
}
