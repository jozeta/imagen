import Foundation

/// A fictional adult kept by name for Adult styles: a description put at the start of the prompt, so the same look
/// comes back. No seed (it would also freeze pose and framing). Checked by the content limits as if with an Adult
/// style when made and again when read back; the job checks the prompt as always.
public struct SavedCharacter: Codable, Equatable, Identifiable, Sendable {
    public enum Problem: Error, Equatable {
        case noName, noDescription, nameTooLong, descriptionTooLong
        /// `maxCount` are saved already.
        case tooMany
        /// The content limits refuse the name or the description.
        case refused
    }

    public static let maxNameLength = 40
    public static let maxDescriptionLength = 500
    public static let maxCount = 50

    public let id: UUID
    public let name: String
    public let description: String

    public init(id: UUID = UUID(), name: String, description: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Problem.noName }
        guard !description.isEmpty else { throw Problem.noDescription }
        guard name.count <= Self.maxNameLength else { throw Problem.nameTooLong }
        guard description.count <= Self.maxDescriptionLength else { throw Problem.descriptionTooLong }
        for text in [name, description] where
            ContentLimits.check(prompt: text, referencesHaveFace: false, sexualContext: true) != .allowed {
            throw Problem.refused
        }
        self.id = id
        self.name = name
        self.description = description
    }

    private enum CodingKeys: String, CodingKey { case id, name, description }

    /// Stored values are untrusted: read back through the same checks.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: values.decode(UUID.self, forKey: .id), name: values.decode(String.self, forKey: .name),
                      description: values.decode(String.self, forKey: .description))
    }
}

/// Reads a stored list, keeping the characters that still pass and at most `maxCount`.
enum SavedCharacterList {
    private struct Lenient: Decodable {
        let character: SavedCharacter?
        init(from decoder: Decoder) throws { character = try? SavedCharacter(from: decoder) }
    }

    static func decode(_ data: Data?) -> [SavedCharacter] {
        guard let data, let list = try? JSONDecoder().decode([Lenient].self, from: data) else { return [] }
        return Array(list.compactMap(\.character).prefix(SavedCharacter.maxCount))
    }

    static func encode(_ list: [SavedCharacter]) -> Data? {
        try? JSONEncoder().encode(Array(list.prefix(SavedCharacter.maxCount)))
    }
}
