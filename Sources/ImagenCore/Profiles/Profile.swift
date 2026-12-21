/// The look the user asks for: a profile and one of its styles. The UI offers profiles, styles and tasks, never model
/// names; every style runs on the same model.
public enum Profile: String, Codable, CaseIterable, Sendable {
    case photo, artCartoon, text

    public var displayName: String {
        switch self {
        case .photo: return "Photo"
        case .artCartoon: return "Art & Cartoon"
        case .text: return "Text"
        }
    }

    /// The style a profile starts with, and falls back to when a stored one can't be read.
    public var defaultStyle: Style {
        switch self {
        case .photo: return .standard
        case .artCartoon: return .cartoon
        case .text: return .text
        }
    }

    /// The profile's style groups, in menu order.
    public var groups: [StyleGroup] { StyleGroup.allCases.filter { $0.profile == self } }

    /// The profile's styles, in menu order.
    public var styles: [Style] { groups.flatMap(\.styles) }

    /// Text has one style, so it shows no style menu.
    public var hasStyleMenu: Bool { styles.count > 1 }
}

/// A section of a profile's style menu.
public enum StyleGroup: String, CaseIterable, Sendable {
    case photo, cartoon, comics, paintingDrawing, game, design, text

    public var displayName: String {
        switch self {
        case .photo: return "Photo"
        case .cartoon: return "Cartoon"
        case .comics: return "Comics"
        case .paintingDrawing: return "Painting & drawing"
        case .game: return "Game"
        case .design: return "Design"
        case .text: return "Text"
        }
    }

    public var profile: Profile {
        switch self {
        case .photo: return .photo
        case .cartoon, .comics, .paintingDrawing, .game, .design: return .artCartoon
        case .text: return .text
        }
    }

    /// The group's styles, in menu order (the order of `Style`'s cases).
    public var styles: [Style] { Style.allCases.filter { $0.group == self } }
}

/// One look within a profile. A new case doesn't compile until it has a group, a name, a preset
/// (`ProfilePreset.style(for:)`) and a size rule (`carriesLettering`).
public enum Style: String, Codable, CaseIterable, Sendable {
    // Photo
    case standard, portrait, cinematic, productShot, vintageFilm, blackAndWhite
    // Art & Cartoon
    case cartoon, mangaAnime, animation3D
    case modernSuperhero, darkAntihero, silverAge, noirGraphicNovel, ligneClaire, indieComics
    case art, watercolour, oilPainting, pencilSketch, lineArt
    case pixelArt, isometric, lowPoly
    case logoIcon, sticker, poster, conceptArt
    // Text
    case text

    public var group: StyleGroup {
        switch self {
        case .standard, .portrait, .cinematic, .productShot, .vintageFilm, .blackAndWhite: return .photo
        case .cartoon, .mangaAnime, .animation3D: return .cartoon
        case .modernSuperhero, .darkAntihero, .silverAge, .noirGraphicNovel, .ligneClaire, .indieComics: return .comics
        case .art, .watercolour, .oilPainting, .pencilSketch, .lineArt: return .paintingDrawing
        case .pixelArt, .isometric, .lowPoly: return .game
        case .logoIcon, .sticker, .poster, .conceptArt: return .design
        case .text: return .text
        }
    }

    public var profile: Profile { group.profile }

    public var displayName: String {
        switch self {
        case .standard: return "Standard"
        case .portrait: return "Portrait"
        case .cinematic: return "Cinematic"
        case .productShot: return "Product shot"
        case .vintageFilm: return "Vintage film"
        case .blackAndWhite: return "Black & white"
        case .cartoon: return "Cartoon"
        case .mangaAnime: return "Manga/Anime"
        case .animation3D: return "3D animation"
        case .modernSuperhero: return "Modern superhero"
        case .darkAntihero: return "90s dark antihero"
        case .silverAge: return "Silver Age"
        case .noirGraphicNovel: return "Noir graphic novel"
        case .ligneClaire: return "Ligne claire"
        case .indieComics: return "Indie comics"
        case .art: return "Art"
        case .watercolour: return "Watercolour"
        case .oilPainting: return "Oil painting"
        case .pencilSketch: return "Pencil sketch"
        case .lineArt: return "Line art"
        case .pixelArt: return "Pixel art"
        case .isometric: return "Isometric"
        case .lowPoly: return "Low poly"
        case .logoIcon: return "Logo / icon"
        case .sticker: return "Sticker"
        case .poster: return "Poster"
        case .conceptArt: return "Concept art"
        case .text: return "Text"
        }
    }

    /// Styles that often carry lettering are made at no more than 1024 (`WorkSizes`): larger sizes garble it.
    public var carriesLettering: Bool {
        switch self {
        case .text, .logoIcon, .sticker, .poster: return true
        case .standard, .portrait, .cinematic, .productShot, .vintageFilm, .blackAndWhite, .cartoon, .mangaAnime,
             .animation3D, .modernSuperhero, .darkAntihero, .silverAge, .noirGraphicNovel, .ligneClaire, .indieComics,
             .art, .watercolour, .oilPainting, .pencilSketch, .lineArt, .pixelArt, .isometric, .lowPoly, .conceptArt:
            return false
        }
    }

    /// "Art & Cartoon / Watercolour", or only the profile when it has one style ("Text"): what history and PNG
    /// metadata record.
    public var recordedName: String {
        profile.hasStyleMenu ? "\(profile.displayName) / \(displayName)" : profile.displayName
    }

    /// The style an earlier version's profile value stands for (it had five profiles and no styles); nil for others.
    public init?(legacyProfile value: String?) {
        switch value {
        case "photo": self = .standard
        case "cartoon": self = .cartoon
        case "mangaAnime": self = .mangaAnime
        case "art": self = .art
        case "text": self = .text
        default: return nil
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
