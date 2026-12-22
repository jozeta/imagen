import Foundation

/// Settings → Adult content's blur switch and the saved characters: saved, then pushed into the studio.
public extension AppServices {
    func setBlurAdultThumbnails(_ isOn: Bool) {
        settings.blurAdultThumbnails = isOn
        studio.blurAdultThumbnails = isOn
    }

    /// Saves a new character, or changes the one with `replacing`'s id in place; throws `SavedCharacter.Problem`.
    @discardableResult
    func saveCharacter(name: String, description: String, replacing id: UUID? = nil) throws -> SavedCharacter {
        var list = settings.characters
        let index = id.flatMap { id in list.firstIndex { $0.id == id } }
        guard index != nil || list.count < SavedCharacter.maxCount else { throw SavedCharacter.Problem.tooMany }
        let character = try SavedCharacter(id: index.map { list[$0].id } ?? UUID(), name: name, description: description)
        if let index { list[index] = character } else { list.append(character) }
        settings.characters = list
        studio.characters = settings.characters
        return character
    }

    func deleteCharacter(_ id: UUID) {
        settings.characters.removeAll { $0.id == id }
        studio.characters = settings.characters
    }
}
