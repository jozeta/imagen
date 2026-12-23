import Foundation

/// The studio's Adult extras state, stored as one value.
struct AdultExtras {
    var blurThumbnails = true
    var revealed: Set<UUID> = []
    var characters: [SavedCharacter] = []
    /// The Avoid choices made this session (never saved).
    var avoid: Set<AvoidChoice> = []
    /// The Uncensored styles whose images Z-Image Base would make (`AppServices` keeps it current).
    var steeredStyles: Set<Style> = []
}

extension StudioState {
    func setSteeredStyles(_ styles: Set<Style>) {
        if styles != adultExtras.steeredStyles { adultExtras.steeredStyles = styles }
    }
}

/// Adult extras in the studio: the Details and Characters menus, blurred Adult thumbnails, and More like this.
public extension StudioState {
    /// Adult thumbnails stay blurred until shown (Settings, kept current by `AppServices`).
    var blurAdultThumbnails: Bool {
        get { adultExtras.blurThumbnails }
        set { adultExtras.blurThumbnails = newValue }
    }

    /// The thumbnails shown this session (never saved).
    internal(set) var revealed: Set<UUID> {
        get { adultExtras.revealed }
        set { adultExtras.revealed = newValue }
    }

    /// The saved characters for the Characters menu (kept current by `AppServices`).
    var characters: [SavedCharacter] {
        get { adultExtras.characters }
        set { adultExtras.characters = newValue }
    }
    /// The Avoid choices, in menu order.
    var avoid: [AvoidChoice] { AvoidChoice.allCases.filter(adultExtras.avoid.contains) }

    /// Generate Image with a style whose images Z-Image Base would make: the Avoid choices apply and are offered.
    var avoidApplies: Bool { mode == .create && style.isAdult && adultExtras.steeredStyles.contains(style) }

    /// Turns an Avoid choice on or off.
    func toggleAvoid(_ choice: AvoidChoice) {
        if adultExtras.avoid.remove(choice) == nil { adultExtras.avoid.insert(choice) }
    }

    /// Adds a Details phrase at the end of the description.
    func addDetail(_ phrase: String) {
        prompt = Self.joined(prompt, phrase)
    }

    /// Puts a saved character's description at the start of the description, where it can be read and changed.
    func useCharacter(_ character: SavedCharacter) {
        prompt = Self.joined(character.description, prompt)
    }

    /// An Adult image's thumbnail is blurred until it is shown once in this session (unless blurring is off).
    func isBlurred(_ item: HistoryItem) -> Bool {
        blurAdultThumbnails && (item.style.isAdult || item.provenanceClaimed) && !revealed.contains(item.id)
    }

    /// More like this: a Generate Image item made without reference images, whose style is still allowed (Adult content
    /// on for an Adult one) and has its model, while nothing else runs.
    func canMakeMoreLike(_ item: HistoryItem) -> Bool {
        item.task == .create && item.references.isEmpty && !isRunning && !isImproving && !isSelecting
            && !isAddingReferences && allowed(item.style) == item.style
            && isAvailable(item.style.isAdult ? .adult : .generate)
    }

    /// Puts the item's settings back (Use again) and makes a new image from them with a new seed.
    func moreLikeThis(_ item: HistoryItem) {
        guard canMakeMoreLike(item) else { return }
        useAgain(item)
        generate()
    }

    /// `first, second` with the stray commas and spaces between them taken out; either may be empty.
    private static func joined(_ first: String, _ second: String) -> String {
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ","))
        return [first, second].map { $0.trimmingCharacters(in: trim) }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
