/// The look the user asks for. The UI offers profiles and tasks, never model names.
public enum Profile: String, Codable, CaseIterable, Sendable {
    case photo, cartoon, mangaAnime, art, text

    public var displayName: String {
        switch self {
        case .photo: return "Photo"
        case .cartoon: return "Cartoon"
        case .mangaAnime: return "Manga/Anime"
        case .art: return "Art"
        case .text: return "Text"
        }
    }
}

/// What the user wants done: a new image, a masked object replaced or removed, or an edit by instruction.
public enum ImageTask: String, Codable, CaseIterable, Sendable {
    case create, replace, remove, instruct

    /// The kind of model work the task runs, which decides its memory peak. Remove is a Replace with a fill prompt.
    public var workKind: WorkKind {
        switch self {
        case .create: return .create
        case .replace, .remove: return .replace
        case .instruct: return .instruct
        }
    }
}

/// The kind of model work, as measured for the catalog's memory peaks.
public enum WorkKind: String, Codable, CaseIterable, Sendable {
    case create, replace, instruct
}

/// The shape of a created image. A work size's `side` is the side of a square with the same pixel budget.
public enum AspectRatio: String, CaseIterable, Sendable {
    case square, landscape, portrait

    /// Pixel size for a work size: square is side × side; landscape is about 19:13 (608×416 at 512,
    /// 2432×1664 at 2048) with about the same pixel count; portrait is landscape turned. Every value is a multiple of 16.
    public func size(side: Int) -> (width: Int, height: Int) {
        let long = Self.multipleOf16(side * 19 / 16), short = Self.multipleOf16(side * 13 / 16)
        switch self {
        case .square: return (Self.multipleOf16(side), Self.multipleOf16(side))
        case .landscape: return (long, short)
        case .portrait: return (short, long)
        }
    }

    private static func multipleOf16(_ value: Int) -> Int {
        max(16, (value + 8) / 16 * 16)
    }
}
