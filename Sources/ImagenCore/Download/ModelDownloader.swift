import CryptoKit
import Foundation

public enum DownloadError: Error, Equatable {
    case notEnoughDisk(needed: Int64, available: Int64)
    case hashMismatch(file: String)
    case badStatus(Int)
    case disallowedHost
    case cancelled
    case network(String)
    /// Hugging Face refused a model marked "Needs account" (401/403): the user isn't signed in, or hasn't accepted
    /// the model's terms on its page. Never carries the token.
    case needsAccess(repo: String)
    /// Hugging Face refused a model marked "Needs account" because no token could be read for it (signed out meanwhile,
    /// an unreadable Keychain) or it didn't accept the token sent (401: revoked or expired): sign in again.
    case needsSignIn
    /// A model zip matched its pin but what it holds didn't pass the unpack checks (`Unpacker`); the zip's path.
    case badArchive(file: String)
}

/// Unpacks a verified model zip into its component's folder (`Unpacker.unpack`); tests stand in for it.
typealias ArchiveUnpack = @Sendable (_ archive: URL, _ file: ModelFile, _ folder: URL) throws -> Void

/// The app's only network code: downloads a variant's pinned model files from Hugging Face into a `ModelStore`.
///
/// Every request goes to `https://huggingface.co/<repo>/resolve/<40-hex revision>/<path>`, without a cookie or any
/// credential, except that a model marked `needsAccount` sends the user's Hugging Face token (`Authorization: Bearer`)
/// to `https://huggingface.co` itself. Redirects are followed only to `https` Hugging Face hosts and never carry a
/// cookie on; a gated request's token goes along only when the redirect stays on `https://huggingface.co` (never to
/// the file CDN or any other host). Each file streams into
/// `<file>.partial` while it is hashed with SHA-256; it moves into place only when its size and hash match the
/// catalog, and the component's marker (with each file's verified size and date) is written only after every file
/// has. An interrupted download resumes with a `Range` request. A model zip is then unpacked and checked (`Unpacker`) and
/// kept beside what it unpacked to, so a damaged unpacked file is reinstalled from it without the network.
public actor ModelDownloader {
    /// Free space kept on top of the bytes still to download.
    static let diskMargin: Int64 = 1 << 30
    private static let hashChunk = 8 << 20

    let store: ModelStore
    private let session: URLSession
    /// The user's Hugging Face token, read once per download of a model marked `needsAccount`.
    private let token: @Sendable () -> String?
    let diskSpace: @Sendable (URL) -> Int64
    private let writeChunk: @Sendable (FileHandle, Data) throws -> Void
    let unpack: ArchiveUnpack
    /// Component installs in progress, by component ID. Variants share components (every one shares the VAE), so a
    /// second download of a component waits for the running one instead of writing the same partial file.
    private var inFlight: [String: Flight] = [:]

    /// A running install and the meter of the caller that started it.
    private struct Flight {
        let task: Task<Void, Error>
        let meter: ProgressMeter
    }

    /// A session that keeps nothing: no cache, no cookies, no stored credentials.
    public static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        return URLSession(configuration: config)
    }

    public init(store: ModelStore, session: URLSession = ModelDownloader.makeSession(), token: @escaping @Sendable () -> String? = { nil },
                diskSpace: @escaping @Sendable (URL) -> Int64 = { ModelDownloader.availableDiskSpace($0) }) {
        self.init(store: store, session: session, token: token, diskSpace: diskSpace) { try $0.write(contentsOf: $1) }
    }

    /// Tests: `writeChunk` stands in for writing a received chunk to the partial file, `unpack` for unpacking a zip.
    init(store: ModelStore, session: URLSession, token: @escaping @Sendable () -> String? = { nil },
         diskSpace: @escaping @Sendable (URL) -> Int64, writeChunk: @escaping @Sendable (FileHandle, Data) throws -> Void,
         unpack: @escaping ArchiveUnpack = ModelDownloader.unpackArchive) {
        self.store = store
        self.session = session
        self.token = token
        self.diskSpace = diskSpace
        self.writeChunk = writeChunk
        self.unpack = unpack
    }

    /// Space available for important downloads on the volume holding `url` (or its nearest existing parent).
    public static func availableDiskSpace(_ url: URL) -> Int64 {
        var probe = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: probe.path), probe.path != "/" {
            probe = probe.deletingLastPathComponent()
        }
        let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// `https://huggingface.co/<repo>/resolve/<revision>/<path>`, pinned to the component's revision.
    public static func url(for component: ModelComponent, file: ModelFile) throws -> URL {
        let repoParts = component.repo.split(separator: "/", omittingEmptySubsequences: false)
        guard repoParts.count == 2, repoParts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw DownloadError.network("Invalid model repository")
        }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "huggingface.co"
        parts.path = "/\(component.repo)/resolve/\(component.revision)/\(file.path)"
        guard let url = parts.url else { throw DownloadError.network("Invalid model address") }
        return url
    }

    /// `https://huggingface.co/<repo>`, the model's page (where a gated model's terms are accepted); nil for anything
    /// but `<owner>/<name>` made of letters, digits, `-`, `_` and `.`.
    public static func modelPage(repo: String) -> URL? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        let parts = repo.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ part in
            !part.isEmpty && part != "." && part != ".." && part.unicodeScalars.allSatisfy { allowed.contains($0) }
        }) else { return nil }
        return URL(string: "https://huggingface.co/\(repo)")
    }

    /// Whether a request to `url` may carry the user's token: only `https` on `huggingface.co` itself, default port.
    static func mayCarryToken(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "huggingface.co" && (url.port ?? 443) == 443
    }

    /// Only `https` on `huggingface.co` or its subdomains, or on `hf.co` subdomains (Hugging Face's file CDN;
    /// observed 2026-12-21: a pinned VAE file redirects to `us.aws.cdn.hf.co`).
    static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "huggingface.co" || host.hasSuffix(".huggingface.co") || host.hasSuffix(".hf.co")
    }

    /// Downloads and installs the variant's components that are not installed yet.
    /// `progress` gets the fraction of the bytes still to download, at most about ten times a second, ending at 1.
    /// `sentToken`, when given, is the token a model marked "Needs account" sends (already read by the caller), in place
    /// of the downloader's own provider.
    public func download(_ variant: ModelVariant, catalog: ModelCatalog, sentToken: String?? = nil,
                         progress: @escaping @Sendable (Double) -> Void) async throws {
        let needed = catalog.components(of: variant).filter { !store.isInstalled($0) }
        let remaining = store.bytesToDownload(variant, in: catalog)
        if !needed.isEmpty {
            // An archive's files take room twice more: unpacked, and compiled for Core ML on first use. A plain file in
            // a Core ML package folder once more: compiled.
            let unpacked = needed.flatMap(\.files).flatMap { $0.unpack ?? [] }.reduce(Int64(0)) { $0 + $1.size }
            let compiled = needed.flatMap(\.files).filter { $0.installRelativePath.contains(".mlpackage/") }
                .reduce(Int64(0)) { $0 + $1.size }
            let required = remaining + Self.diskMargin + 2 * unpacked + compiled
            let available = diskSpace(store.root)
            guard available >= required else { throw DownloadError.notEnoughDisk(needed: required, available: available) }
        }
        let meter = ProgressMeter(total: remaining, report: progress)
        let gated = variant.needsAccount == true
        let access = Access(gated: gated, token: gated ? (sentToken ?? token()) : nil)
        for component in needed {
            try await installOnce(component, access: access, meter: meter)
        }
        meter.finish()
    }

    /// Installs the component unless it is installed already, joining a download of it that is already running.
    /// A joined download that fails or is cancelled is not this caller's failure: it then installs it itself. A caller
    /// that waits can be cancelled while it waits (the download it joined carries on), and its progress follows the
    /// download it joined.
    private func installOnce(_ component: ModelComponent, access: Access, meter: ProgressMeter) async throws {
        while !store.isInstalled(component) {
            if Task.isCancelled { throw DownloadError.cancelled }
            if let running = inFlight[component.id] {
                try await wait(for: running, mirroringTo: meter)
                continue
            }
            let task = Task { try await self.install(component, access: access, meter: meter) }
            inFlight[component.id] = Flight(task: task, meter: meter)
            defer { inFlight[component.id] = nil }
            try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            return
        }
    }

    /// Returns when the other caller's install ends, however it ends; throws `.cancelled` if this caller is cancelled
    /// first. Cancelling here never cancels the install being waited for.
    private func wait(for running: Flight, mirroringTo meter: ProgressMeter) async throws {
        running.meter.addMirror(meter)
        defer { running.meter.removeMirror(meter) }
        let waiter = JoinWaiter()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                waiter.install(continuation)
                Task {
                    _ = try? await running.task.value
                    waiter.wake()
                }
            }
        } onCancel: {
            waiter.wake()
        }
        if Task.isCancelled { throw DownloadError.cancelled }
    }

    // MARK: - Components and files

    private func install(_ component: ModelComponent, access: Access, meter: ProgressMeter) async throws {
        // A marker left from another revision must not make a half-replaced component count as installed.
        try Self.removeIfPresent(store.markerURL(of: component))
        for file in component.files {
            try await fetch(file, of: component, access: access, meter: meter)
        }
        for file in component.files where file.unpack != nil {
            try await unpackOffActor(file, of: component)
        }
        // Every file's hash matched as it was fetched or unpacked (or, for one already in place, just now): stamp them.
        try store.writeVerifiedMarker(for: component)
    }

    private func fetch(_ file: ModelFile, of component: ModelComponent, access: Access,
                       meter: ProgressMeter) async throws {
        if Task.isCancelled { throw DownloadError.cancelled }
        let fileManager = FileManager.default
        let final = store.fileURL(file, of: component)
        let partial = store.partialURL(file, of: component)
        try fileManager.createDirectory(at: final.deletingLastPathComponent(), withIntermediateDirectories: true)

        // A file already in place (an earlier run stopped before the marker) is kept only if it verifies.
        if ModelStore.regularFileSize(at: final) == file.size,
           try await Self.hashOffPool(final).finalize().hexString == file.sha256 {
            return
        }
        try Self.removeIfPresent(final)

        var hasher = SHA256()
        var length: Int64 = 0
        if let size = ModelStore.regularFileSize(at: partial), size <= file.size {
            hasher = try await Self.hashOffPool(partial)
            length = size
        } else {
            try Self.removeIfPresent(partial)
            guard fileManager.createFile(atPath: partial.path, contents: nil) else {
                throw DownloadError.network("Could not create \(partial.lastPathComponent)")
            }
        }

        if length < file.size {
            let request = try Self.request(for: file, of: component, access: access, from: length)
            do {
                (hasher, length) = try await transfer(file, request: request, to: partial, from: (hasher, length),
                                                      meter: meter)
            } catch let refusal as HTTPRefusal {
                throw Self.error(for: refusal, access: access, repo: component.repo)
            }
        }

        guard length == file.size, hasher.finalize().hexString == file.sha256 else {
            try? fileManager.removeItem(at: partial)
            throw DownloadError.hashMismatch(file: file.path)
        }
        try fileManager.moveItem(at: partial, to: final)
        // The stream verified; the file on disk must still be the one that was streamed.
        guard ModelStore.regularFileSize(at: final) == file.size else {
            try? fileManager.removeItem(at: final)
            throw DownloadError.hashMismatch(file: file.path)
        }
    }

    /// What a 401/403 means for a model marked "Needs account", answered by huggingface.co itself: no token could be
    /// read, or a 401 to the token sent (Hugging Face didn't accept it), means sign in again; a 403 to a token means its
    /// terms aren't accepted. Anything else is a bad status.
    private static func error(for refusal: HTTPRefusal, access: Access, repo: String) -> DownloadError {
        guard access.gated, refusal.fromHuggingFace else { return .badStatus(refusal.status) }
        return access.token == nil || refusal.status == 401 ? .needsSignIn : .needsAccess(repo: repo)
    }

    /// The file's pinned request: no cookies, a `Range` when resuming from `offset`, and the token only for a model
    /// marked `needsAccount` and only to `https://huggingface.co` itself.
    private static func request(for file: ModelFile, of component: ModelComponent, access: Access,
                                from offset: Int64) throws -> URLRequest {
        let url = try url(for: component, file: file)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpShouldHandleCookies = false
        if let token = access.token, mayCarryToken(url) {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        return request
    }

    /// Streams the rest of the file into `partial`, continuing from `start` (the hash and length of what it holds).
    private func transfer(_ file: ModelFile, request: URLRequest, to partial: URL,
                          from start: (hasher: SHA256, length: Int64), meter: ProgressMeter) async throws -> (SHA256, Int64) {
        let (hasher, length) = start
        let handle = try FileHandle(forWritingTo: partial)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let transfer = FileTransfer(handle: handle, hasher: hasher, length: length, limit: file.size, file: file.path,
                                    meter: meter, writeChunk: writeChunk)
        do {
            try await transfer.run(request, in: session)
            return transfer.state
        } catch let error as DownloadError {
            if case .hashMismatch = error { try? FileManager.default.removeItem(at: partial) }
            throw error
        } catch let refusal as HTTPRefusal {
            throw refusal
        } catch is CancellationError {
            throw DownloadError.cancelled
        } catch {
            if Self.isOutOfSpace(error) {
                // Free what this file took; the rest of the download needs the room more than a resume does.
                try? FileManager.default.removeItem(at: partial)
                let required = file.size + Self.diskMargin
                throw DownloadError.notEnoughDisk(needed: required, available: diskSpace(store.root))
            }
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw DownloadError.cancelled }
            throw DownloadError.network(error.localizedDescription)
        }
    }

    // MARK: - Helpers

    private static func removeIfPresent(_ url: URL) throws {
        // `attributesOfItem` does not follow a symbolic link, so a link itself is removed, never its target.
        guard (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil else { return }
        try FileManager.default.removeItem(at: url)
    }

    private static func hasher(ofFileAt url: URL) throws -> SHA256 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: hashChunk), !chunk.isEmpty {
            if Task.isCancelled { throw DownloadError.cancelled }
            hasher.update(data: chunk)
        }
        return hasher
    }

    /// Hashes a file (up to several GB) on a detached utility task, off the actor and the caller's executor.
    /// Cancelling the caller cancels the hashing.
    private static func hashOffPool(_ url: URL) async throws -> SHA256 {
        let work = Task.detached(priority: .utility) { try hasher(ofFileAt: url) }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    static func isOutOfSpace(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError { return true }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? Error { return isOutOfSpace(underlying) }
        return false
    }
}

/// Whether a download is of a model marked `needsAccount`, and the token it sends to `huggingface.co` (nil when the user
/// isn't signed in). Its descriptions never show the token.
private struct Access: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let gated: Bool
    let token: String?

    var description: String { "Access(gated: \(gated), token: \(token == nil ? "none" : "redacted"))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["gated": gated], displayStyle: .struct) }
}

extension SHA256.Digest {
    /// Lowercase hex, as the catalog writes hashes.
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}

/// Wakes one waiting continuation exactly once, whichever of "the awaited task ended" and "the waiter was cancelled"
/// comes first (and also when that happens before the continuation is installed).
private final class JoinWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var woken = false

    func install(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        if woken {
            lock.unlock()
            continuation.resume()
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func wake() {
        lock.lock()
        woken = true
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume()
    }
}
