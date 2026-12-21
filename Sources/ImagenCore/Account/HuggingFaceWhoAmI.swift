import Foundation

/// Checks a token with one request to `https://huggingface.co/api/whoami-v2`, made only when the user presses Save in
/// Settings → General. The request follows no redirect, sends no cookie and never answers an authentication challenge
/// with a credential; nothing of it is logged.
public enum HuggingFaceWhoAmI {
    public enum Result: Equatable, Sendable {
        /// Hugging Face accepted the token; the account name when the answer had a usable one.
        case accepted(name: String?)
        /// 401: Hugging Face didn't accept the token.
        case rejected
        /// No answer, or one that says nothing about the token (another status, a redirect).
        case unreachable
    }

    static let url = URL(string: "https://huggingface.co/api/whoami-v2")!
    static let maxNameLength = 100

    /// A session with no cache, no cookies and no stored credentials.
    public static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }

    /// `session` is for tests; without one, the check makes its own and invalidates it when done.
    public static func check(_ token: HuggingFaceToken, session given: URLSession? = nil) async -> Result {
        let session = given ?? makeSession()
        defer { if given == nil { session.finishTasksAndInvalidate() } }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request, delegate: NoRedirects()),
              let http = response as? HTTPURLResponse, http.url?.host == url.host else {
            return .unreachable
        }
        switch http.statusCode {
        case 200: return .accepted(name: name(from: data))
        case 401: return .rejected
        default: return .unreachable
        }
    }

    /// The JSON's `name`, without control characters, trimmed, at most 100 characters; nil when there is no usable one.
    static func name(from data: Data) -> String? {
        guard data.count <= 1 << 20,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = object["name"] as? String else { return nil }
        let scalars = raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let name = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(maxNameLength))
    }
}

/// Refuses every redirect and every authentication challenge but the server's own trust check.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // whoami never redirects; one that does is no answer about the token. Stop at once.
        task.cancel()
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}
