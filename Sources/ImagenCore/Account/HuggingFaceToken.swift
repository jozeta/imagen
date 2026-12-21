import Foundation

public enum HuggingFaceTokenError: Error, Equatable, Sendable {
    /// Not `hf_` followed by 20–200 ASCII letters and digits. Never carries the text.
    case malformed
}

/// A Hugging Face access token that has passed validation: `hf_` followed by 20–200 ASCII letters and digits, so it
/// can never carry a space, a line break, a colon or a control character into a request header.
///
/// No description, debug description or mirror of it shows the token.
public struct HuggingFaceToken: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable {
    static let prefix = "hf_"
    static let bodyLengths = 20...200

    /// The token itself: only for the `Authorization` header of a request to `huggingface.co` and for the Keychain.
    public let value: String

    /// Trims surrounding whitespace and line breaks, then checks the form.
    public init(validating text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(Self.prefix) else { throw HuggingFaceTokenError.malformed }
        let body = trimmed.unicodeScalars.dropFirst(Self.prefix.unicodeScalars.count)
        guard Self.bodyLengths.contains(body.count),
              body.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0)) }) else {
            throw HuggingFaceTokenError.malformed
        }
        value = trimmed
    }

    public var description: String { "HuggingFaceToken(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}
