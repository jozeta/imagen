import Foundation

public enum HistoryError: Error, Equatable {
    /// The history file (the URL) couldn't be read and couldn't be moved aside, so this session leaves it untouched.
    case readOnly(URL)
}

/// One finished job: the saved PNG and what made it.
public struct HistoryItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var file: URL
    public var date: Date
    public var task: ImageTask
    /// The look it was made with; its profile is `style.profile`.
    public var style: Style
    /// The user's own text (not the styled prompt the model got); empty for Remove.
    public var prompt: String
    public var variantID: String
    public var seed: UInt64
    public var width: Int
    public var height: Int

    public init(id: UUID = UUID(), file: URL, date: Date, task: ImageTask, style: Style, prompt: String,
                variantID: String, seed: UInt64, width: Int, height: Int) {
        self.id = id
        self.file = file
        self.date = date
        self.task = task
        self.style = style
        self.prompt = prompt
        self.variantID = variantID
        self.seed = seed
        self.width = width
        self.height = height
    }

    private enum CodingKeys: String, CodingKey {
        case id, file, date, task, style, prompt, variantID, seed, width, height
        /// Written by earlier versions in place of `style`: one of five profiles.
        case profile
    }

    /// Reads items earlier versions wrote with a `profile` and no `style`; a style that can't be read is Photo's.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        file = try container.decode(URL.self, forKey: .file)
        date = try container.decode(Date.self, forKey: .date)
        task = try container.decode(ImageTask.self, forKey: .task)
        let stored = try container.decodeIfPresent(String.self, forKey: .style).flatMap(Style.init(rawValue:))
        let legacy = try container.decodeIfPresent(String.self, forKey: .profile)
        style = stored ?? Style(legacyProfile: legacy) ?? Profile.photo.defaultStyle
        prompt = try container.decode(String.self, forKey: .prompt)
        variantID = try container.decode(String.self, forKey: .variantID)
        seed = try container.decode(UInt64.self, forKey: .seed)
        width = try container.decode(Int.self, forKey: .width)
        height = try container.decode(Int.self, forKey: .height)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(file, forKey: .file)
        try container.encode(date, forKey: .date)
        try container.encode(task, forKey: .task)
        try container.encode(style, forKey: .style)
        try container.encode(prompt, forKey: .prompt)
        try container.encode(variantID, forKey: .variantID)
        try container.encode(seed, forKey: .seed)
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
    }
}

/// The list of finished jobs, newest first, kept in one JSON file (by default
/// `~/Library/Application Support/imagen/history.json`) and written atomically after every change.
/// Only the newest `limit` items are kept; dropping an item never deletes its image.
public actor HistoryStore {
    public static let limit = 500

    private let file: URL
    private var items: [HistoryItem]
    /// Set when an unreadable file couldn't be moved aside: nothing is written this session, so it is never lost.
    private let readOnly: Bool

    /// `~/Library/Application Support/imagen/history.json`.
    public static var defaultFile: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("imagen/history.json", isDirectory: false)
    }

    /// Loads the file. A missing file is an empty history; a file that can't be read as history is moved aside to
    /// `history.corrupt-<yyyy-MM-dd-HH.mm.ss>.json` next to it (kept for the user, never deleted) and history starts empty.
    /// If it can't be moved aside, history starts empty and read-only: `add` and `remove` throw `HistoryError.readOnly`.
    public init(file: URL) {
        self.file = file
        (items, readOnly) = Self.load(file)
    }

    /// Newest first.
    public func all() -> [HistoryItem] {
        items
    }

    public func add(_ item: HistoryItem) throws {
        var updated = items
        let index = updated.firstIndex { $0.date < item.date } ?? updated.endIndex
        updated.insert(item, at: index)
        if updated.count > Self.limit { updated.removeLast(updated.count - Self.limit) }
        try save(updated)
        items = updated
    }

    /// Removes the item with this id from the history (its image stays); an unknown id changes nothing.
    public func remove(id: UUID) throws {
        let updated = items.filter { $0.id != id }
        guard updated.count != items.count else { return }
        try save(updated)
        items = updated
    }

    // MARK: - File

    private func save(_ list: [HistoryItem]) throws {
        guard !readOnly else { throw HistoryError.readOnly(file) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(list).write(to: file, options: .atomic)
    }

    private static func load(_ file: URL) -> (items: [HistoryItem], readOnly: Bool) {
        guard FileManager.default.fileExists(atPath: file.path) else { return ([], false) }
        if let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([HistoryItem].self, from: data) {
            return (list.sorted { $0.date > $1.date }, false)
        }
        return ([], !moveAside(file))
    }

    /// Whether the file was moved aside.
    private static func moveAside(_ file: URL) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HH.mm.ss"
        let stamp = formatter.string(from: Date())
        let folder = file.deletingLastPathComponent()
        for attempt in 1...100 {
            let suffix = attempt == 1 ? "" : "-\(attempt)"
            let target = folder.appendingPathComponent("history.corrupt-\(stamp)\(suffix).json")
            do {
                try FileManager.default.moveItem(at: file, to: target)
                return true
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            } catch {
                return false
            }
        }
        return false
    }
}
