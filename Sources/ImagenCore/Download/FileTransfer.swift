import CryptoKit
import Foundation

/// Reports the fraction of `total` bytes received, at most about ten times a second.
final class ProgressMeter: @unchecked Sendable {
    private let lock = NSLock()
    private let total: Int64
    private let report: @Sendable (Double) -> Void
    private var done: Int64 = 0
    private var lastReport: UInt64 = 0
    private var mirrors: [ProgressMeter] = []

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
        let copies = mirrors
        lock.unlock()
        if due { report(fraction) }
        for mirror in copies { mirror.add(bytes) }
    }

    /// Passes every byte this meter counts on to `meter` too, until `removeMirror`: a caller waiting for a download
    /// someone else runs follows its progress this way.
    func addMirror(_ meter: ProgressMeter) {
        lock.lock()
        mirrors.append(meter)
        lock.unlock()
    }

    func removeMirror(_ meter: ProgressMeter) {
        lock.lock()
        mirrors.removeAll { $0 === meter }
        lock.unlock()
    }

    func finish() {
        report(1)
    }
}

/// A 401 or 403 answer, and whether `huggingface.co` itself gave it (not the file CDN): the downloader decides what
/// it means for the model.
struct HTTPRefusal: Error, Equatable {
    let status: Int
    let fromHuggingFace: Bool
}

/// One file's request: streams the body into the partial file and the hasher, and enforces the host policy.
final class FileTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle
    private let limit: Int64
    private let file: String
    private let meter: ProgressMeter
    private let writeChunk: @Sendable (FileHandle, Data) throws -> Void
    private let resumeOffset: Int64
    private var hasher: SHA256
    private var length: Int64
    private var failure: Error?
    private var cancelled = false
    private var task: URLSessionDataTask?
    private var continuation: CheckedContinuation<Void, Error>?

    init(handle: FileHandle, hasher: SHA256, length: Int64, limit: Int64, file: String, meter: ProgressMeter,
         writeChunk: @escaping @Sendable (FileHandle, Data) throws -> Void) {
        self.writeChunk = writeChunk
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
        // A gated request's token (only ever set for huggingface.co) follows a redirect that stays on huggingface.co
        // (a cache path, a renamed repository), and never one to the file CDN or any other host.
        if let token = task.originalRequest?.value(forHTTPHeaderField: "Authorization"),
           ModelDownloader.mayCarryToken(url) {
            next.setValue(token, forHTTPHeaderField: "Authorization")
        }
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
        case 401, 403:
            fail(HTTPRefusal(status: http.statusCode, fromHuggingFace: ModelDownloader.mayCarryToken(url)), dataTask)
            completionHandler(.cancel)
        default:
            fail(DownloadError.badStatus(http.statusCode), dataTask)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard append(data, dataTask) else { return }
        meter.add(data.count)
    }

    /// Writes and hashes one chunk; false when the transfer has failed.
    private func append(_ data: Data, _ dataTask: URLSessionDataTask) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard failure == nil else { return false }
        guard length + Int64(data.count) <= limit else {
            // More bytes than the catalog size can never verify; stop before they fill the disk.
            fail(DownloadError.hashMismatch(file: file), dataTask)
            return false
        }
        do {
            try writeChunk(handle, data)
        } catch {
            fail(error, dataTask)
            return false
        }
        hasher.update(data: data)
        length += Int64(data.count)
        return true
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
