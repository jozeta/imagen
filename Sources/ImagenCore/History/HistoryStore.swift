import Foundation

public enum HistoryError: Error, Equatable {
    /// The history file couldn't be read and couldn't be moved aside, so this session leaves it untouched.
    case readOnly
}

/// One finished job: the saved PNG and what made it.
public struct HistoryItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var file: URL
    public var date: Date
    public var task: ImageTask
    public var profile: Profile
    /// The user's own text (not the styled prompt the model got); empty for Remove.
    public var prompt: String
    public var variantID: String
    public var seed: UInt64
    public var width: Int
    public var height: Int

    public init(id: UUID = UUID(), file: URL, date: Date, task: ImageTask, profile: Profile, prompt: String,
                variantID: String, seed: UInt64, width: Int, height: Int) {
        self.id = id
        self.file = file
        self.date = date
        self.task = task
        self.profile = profile
        self.prompt = prompt
        self.variantID = variantID
        self.seed = seed
        self.width = width
        self.height = height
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
        guard !readOnly else { throw HistoryError.readOnly }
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
