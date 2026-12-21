import CryptoKit
import Foundation

public enum DownloadError: Error, Equatable {
    case notEnoughDisk(needed: Int64, available: Int64)
    case hashMismatch(file: String)
    case badStatus(Int)
    case disallowedHost
    case cancelled
    case network(String)
}

/// The app's only network code: downloads a variant's pinned model files from Hugging Face into a `ModelStore`.
///
/// Every request goes to `https://huggingface.co/<repo>/resolve/<40-hex revision>/<path>`, without an account, token,
/// cookie or any credential. Redirects are followed only to `https` Hugging Face hosts. Each file streams into
/// `<file>.partial` while it is hashed with SHA-256; it moves into place only when its size and hash match the
/// catalog, and the component's marker is written only after every file has. An interrupted download resumes with a
/// `Range` request.
public actor ModelDownloader {
    /// Free space kept on top of the bytes still to download.
    static let diskMargin: Int64 = 1 << 30
    private static let hashChunk = 8 << 20

    private let store: ModelStore
    private let session: URLSession
    private let diskSpace: @Sendable (URL) -> Int64

    public init(store: ModelStore, session: URLSession = .shared,
                diskSpace: @escaping @Sendable (URL) -> Int64 = { ModelDownloader.availableDiskSpace($0) }) {
        self.store = store
        self.session = session
        self.diskSpace = diskSpace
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

    /// Only `https` on `huggingface.co` or its subdomains, or on `hf.co` subdomains (Hugging Face's file CDN;
    /// observed 2026-12-21: a pinned VAE file redirects to `us.aws.cdn.hf.co`).
    static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "huggingface.co" || host.hasSuffix(".huggingface.co") || host.hasSuffix(".hf.co")
    }

    /// Downloads and installs the variant's components that are not installed yet.
    /// `progress` gets the fraction of the bytes still to download, at most about ten times a second, ending at 1.
    public func download(_ variant: ModelVariant, catalog: ModelCatalog,
                         progress: @escaping @Sendable (Double) -> Void) async throws {
        let needed = catalog.components(of: variant).filter { !store.isInstalled($0) }
        let remaining = needed.flatMap { component in component.files.map { remainingBytes($0, of: component) } }
            .reduce(0, +)
        if !needed.isEmpty {
            let required = remaining + Self.diskMargin
            let available = diskSpace(store.root)
            guard available >= required else { throw DownloadError.notEnoughDisk(needed: required, available: available) }
        }
        let meter = ProgressMeter(total: remaining, report: progress)
        for component in needed {
            try await install(component, meter: meter)
        }
        meter.finish()
    }

    // MARK: - Components and files

    private func remainingBytes(_ file: ModelFile, of component: ModelComponent) -> Int64 {
        if ModelStore.regularFileSize(at: store.fileURL(file, of: component)) == file.size { return 0 }
        guard let partial = ModelStore.regularFileSize(at: store.partialURL(file, of: component)),
              partial <= file.size else { return file.size }
        return file.size - partial
    }

    private func install(_ component: ModelComponent, meter: ProgressMeter) async throws {
        // A marker left from another revision must not make a half-replaced component count as installed.
        try Self.removeIfPresent(store.markerURL(of: component))
        for file in component.files {
            try await fetch(file, of: component, meter: meter)
        }
        try Data(component.revision.utf8).write(to: store.markerURL(of: component), options: .atomic)
    }

    private func fetch(_ file: ModelFile, of component: ModelComponent, meter: ProgressMeter) async throws {
        if Task.isCancelled { throw DownloadError.cancelled }
        let fileManager = FileManager.default
        let final = store.fileURL(file, of: component)
        let partial = store.partialURL(file, of: component)
        try fileManager.createDirectory(at: final.deletingLastPathComponent(), withIntermediateDirectories: true)

        // A file already in place (an earlier run stopped before the marker) is kept only if it verifies.
        if ModelStore.regularFileSize(at: final) == file.size, try Self.sha256Hex(ofFileAt: final) == file.sha256 {
            return
        }
        try Self.removeIfPresent(final)

        var hasher = SHA256()
        var length: Int64 = 0
        if let size = ModelStore.regularFileSize(at: partial), size <= file.size {
            hasher = try Self.hasher(ofFileAt: partial)
            length = size
        } else {
            try Self.removeIfPresent(partial)
            guard fileManager.createFile(atPath: partial.path, contents: nil) else {
                throw DownloadError.network("Could not create \(partial.lastPathComponent)")
            }
        }

        if length < file.size {
            (hasher, length) = try await transfer(file, of: component, to: partial, from: (hasher, length), meter: meter)
        }

        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard length == file.size, digest == file.sha256 else {
            try? fileManager.removeItem(at: partial)
            throw DownloadError.hashMismatch(file: file.path)
        }
        try fileManager.moveItem(at: partial, to: final)
    }

    /// Streams the rest of the file into `partial`, continuing from `start` (the hash and length of what it holds).
    private func transfer(_ file: ModelFile, of component: ModelComponent, to partial: URL,
                          from start: (hasher: SHA256, length: Int64), meter: ProgressMeter) async throws -> (SHA256, Int64) {
        let (hasher, length) = start
        var request = URLRequest(url: try Self.url(for: component, file: file),
                                 cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpShouldHandleCookies = false
        if length > 0 { request.setValue("bytes=\(length)-", forHTTPHeaderField: "Range") }

        let handle = try FileHandle(forWritingTo: partial)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let transfer = FileTransfer(handle: handle, hasher: hasher, length: length, limit: file.size, file: file.path,
                                    meter: meter)
        do {
            try await transfer.run(request, in: session)
            return transfer.state
        } catch let error as DownloadError {
            if case .hashMismatch = error { try? FileManager.default.removeItem(at: partial) }
            throw error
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

    private static func sha256Hex(ofFileAt url: URL) throws -> String {
        try hasher(ofFileAt: url).finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func isOutOfSpace(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError { return true }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? Error { return isOutOfSpace(underlying) }
        return false
    }
}

/// Reports the fraction of `total` bytes received, at most about ten times a second.
final class ProgressMeter: @unchecked Sendable {
    private let lock = NSLock()
    private let total: Int64
    private let report: @Sendable (Double) -> Void
    private var done: Int64 = 0
    private var lastReport: UInt64 = 0

    init(total: Int64, report: @escaping @Sendable (Double) -> Void) {
        self.total = total
        self.report = report
    }

    func add(_ bytes: Int) {
        lock.lock()
        done += Int64(bytes)
        let now = DispatchTime.now().uptimeNanoseconds
        let due = now - lastReport >= 100_000_000
        if due { lastReport = now }
        let fraction = total > 0 ? min(1, Double(done) / Double(total)) : 1
        lock.unlock()
        if due { report(fraction) }
    }

    func finish() {
        report(1)
    }
}

/// One file's request: streams the body into the partial file and the hasher, and enforces the host policy.
private final class FileTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle
    private let limit: Int64
    private let file: String
    private let meter: ProgressMeter
    private let resumeOffset: Int64
    private var hasher: SHA256
    private var length: Int64
    private var failure: Error?
    private var cancelled = false
    private var task: URLSessionDataTask?
    private var continuation: CheckedContinuation<Void, Error>?

    init(handle: FileHandle, hasher: SHA256, length: Int64, limit: Int64, file: String, meter: ProgressMeter) {
        self.handle = handle
        self.hasher = hasher
        self.length = length
        self.resumeOffset = length
        self.limit = limit
        self.file = file
        self.meter = meter
    }

    var state: (SHA256, Int64) {
        lock.lock()
        defer { lock.unlock() }
        return (hasher, length)
    }

    func run(_ request: URLRequest, in session: URLSession) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if cancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let task = session.dataTask(with: request)
                task.delegate = self
                self.task = task
                self.continuation = continuation
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            lock.lock()
            cancelled = true
            let task = task
            lock.unlock()
            task?.cancel()
        }
    }

    /// Records the first failure and stops the request. Call with the lock held.
    private func fail(_ error: Error, _ task: URLSessionTask) {
        if failure == nil { failure = error }
        task.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, ModelDownloader.isAllowed(url) else {
            lock.lock()
            fail(DownloadError.disallowedHost, task)
            lock.unlock()
            completionHandler(nil)
            return
        }
        var next = request
        next.setValue(nil, forHTTPHeaderField: "Authorization")
        next.setValue(nil, forHTTPHeaderField: "Cookie")
        next.httpShouldHandleCookies = false
        next.setValue(task.originalRequest?.value(forHTTPHeaderField: "Range"), forHTTPHeaderField: "Range")
        completionHandler(next)
    }

    /// Never answers an authentication challenge with a credential; server trust is checked the default way.
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard failure == nil else { return completionHandler(.cancel) }
        guard let http = response as? HTTPURLResponse, let url = http.url, ModelDownloader.isAllowed(url) else {
            fail(DownloadError.disallowedHost, dataTask)
            return completionHandler(.cancel)
        }
        switch http.statusCode {
        case 206 where resumeOffset > 0 && Self.rangeStart(http) == resumeOffset:
            completionHandler(.allow)
        case 200:
            // The server sent the whole file (it ignored or never got a Range): start the file again.
            do {
                try handle.truncate(atOffset: 0)
                hasher = SHA256()
                length = 0
                completionHandler(.allow)
            } catch {
                fail(error, dataTask)
                completionHandler(.cancel)
            }
        default:
            fail(DownloadError.badStatus(http.statusCode), dataTask)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard failure == nil else { return }
        guard length + Int64(data.count) <= limit else {
            // More bytes than the catalog size can never verify; stop before they fill the disk.
            fail(DownloadError.hashMismatch(file: file), dataTask)
            return
        }
        do {
            try handle.write(contentsOf: data)
        } catch {
            fail(error, dataTask)
            return
        }
        hasher.update(data: data)
        length += Int64(data.count)
        meter.add(data.count)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        let outcome: Error? = failure ?? (cancelled ? CancellationError() : error)
        lock.unlock()
        if let outcome {
            continuation?.resume(throwing: outcome)
        } else {
            continuation?.resume()
        }
    }

    /// The first byte of a `Content-Range: bytes <start>-<end>/<total>` header.
    private static func rangeStart(_ response: HTTPURLResponse) -> Int64? {
        guard let value = response.value(forHTTPHeaderField: "Content-Range"), value.hasPrefix("bytes "),
              let dash = value.firstIndex(of: "-") else { return nil }
        return Int64(value[value.index(value.startIndex, offsetBy: 6)..<dash])
    }
}
