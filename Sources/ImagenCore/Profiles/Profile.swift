/// The look the user asks for: one style from one Style menu, in sections. The UI offers styles and tasks, never model
/// names; every style runs on the same model.
///
/// What a style's section means for the logic: Photo styles keep a photographic Remove fill, the others a neutral one;
/// every Text style carries lettering, so it is made at no more than 1024 (`WorkSizes`).
public enum StyleFamily: Sendable {
    case photo, art, text
}

/// A section of the Style menu.
public enum StyleGroup: String, CaseIterable, Sendable {
    case photo, paintingDrawing, cartoonAnime, comic, game3D, design, text
    /// Shown only while Settings → Adult content is on (`menuGroups(adultContent:)`); runs on Z-Image, text only.
    case adult

    public var displayName: String {
        switch self {
        case .photo: return "Photo"
        case .paintingDrawing: return "Painting & drawing"
        case .cartoonAnime: return "Cartoon & anime"
        case .comic: return "Comic"
        case .game3D: return "3D & game"
        case .design: return "Design"
        case .text: return "Text"
        case .adult: return "Uncensored"
        }
    }

    public var family: StyleFamily {
        switch self {
        case .photo: return .photo
        // Adult styles never run Replace or Remove, the only work that reads the family.
        case .paintingDrawing, .cartoonAnime, .comic, .game3D, .design, .adult: return .art
        case .text: return .text
        }
    }

    /// The section's styles, in menu order (the order of `Style`'s cases).
    public var styles: [Style] { Style.allCases.filter { $0.group == self } }

    /// The Style menu's sections: the Adult section only while Adult content is on.
    public static func menuGroups(adultContent: Bool) -> [StyleGroup] {
        allCases.filter { adultContent || $0 != .adult }
    }

    /// The edit toolbar's style list: edits never take an Adult style.
    public static var editGroups: [StyleGroup] { menuGroups(adultContent: false) }
}

/// One look. A new case doesn't compile until it has a section, a name and a preset (`ProfilePreset.style(for:)`).
/// Raw values are stored (settings, history): never change an existing one.
public enum Style: String, Codable, CaseIterable, Sendable {
    // Photo
    case standard, portrait, cinematic, productShot, vintageFilm, blackAndWhite
    // Painting & drawing
    case art, watercolour, oilPainting, pencilSketch, lineArt
    // Cartoon & anime
    case cartoon, mangaAnime
    // Comic
    case modernSuperhero, darkAntihero, silverAge, noirGraphicNovel, ligneClaire, indieComics
    // 3D & game
    case animation3D, pixelArt, isometric, lowPoly
    // Design
    case conceptArt
    // Text
    case text, cleanTypography, neonSign, handLettered, chalkboard, graffiti, blockLetters3D, vintageSignPainting
    case embossedMetal, embroideredPatch, retro70s, logoIcon, sticker, poster
    // Adult (Z-Image, text only, while Adult content is on)
    case adultPhoto, adultPainting, adultIllustration

    /// The style the app starts with, and falls back to when a stored one can't be read.
    public static let defaultStyle: Style = .standard

    public var group: StyleGroup {
        switch self {
        case .standard, .portrait, .cinematic, .productShot, .vintageFilm, .blackAndWhite: return .photo
        case .art, .watercolour, .oilPainting, .pencilSketch, .lineArt: return .paintingDrawing
        case .cartoon, .mangaAnime: return .cartoonAnime
        case .modernSuperhero, .darkAntihero, .silverAge, .noirGraphicNovel, .ligneClaire, .indieComics: return .comic
        case .animation3D, .pixelArt, .isometric, .lowPoly: return .game3D
        case .conceptArt: return .design
        case .text, .cleanTypography, .neonSign, .handLettered, .chalkboard, .graffiti, .blockLetters3D,
             .vintageSignPainting, .embossedMetal, .embroideredPatch, .retro70s, .logoIcon, .sticker, .poster:
            return .text
        case .adultPhoto, .adultPainting, .adultIllustration: return .adult
        }
    }

    /// An Adult style: made by Z-Image from text alone, offered only while Adult content is on.
    public var isAdult: Bool { group == .adult }

    public var family: StyleFamily { group.family }

    public var displayName: String {
        switch self {
        case .standard: return "Standard"
        case .portrait: return "Portrait"
        case .cinematic: return "Cinematic"
        case .productShot: return "Product shot"
        case .vintageFilm: return "Vintage film"
        case .blackAndWhite: return "Black & white"
        case .art: return "Art"
        case .watercolour: return "Watercolour"
        case .oilPainting: return "Oil painting"
        case .pencilSketch: return "Pencil sketch"
        case .lineArt: return "Line art"
        case .cartoon: return "Cartoon"
        case .mangaAnime: return "Manga/Anime"
        case .modernSuperhero: return "Modern superhero"
        case .darkAntihero: return "90s dark antihero"
        case .silverAge: return "Silver Age"
        case .noirGraphicNovel: return "Noir graphic novel"
        case .ligneClaire: return "Ligne claire"
        case .indieComics: return "Indie comics"
        case .animation3D: return "3D animation"
        case .pixelArt: return "Pixel art"
        case .isometric: return "Isometric"
        case .lowPoly: return "Low poly"
        case .conceptArt: return "Concept art"
        case .text: return "Text"
        case .cleanTypography: return "Clean typography"
        case .neonSign: return "Neon sign"
        case .handLettered: return "Hand-lettered script"
        case .chalkboard: return "Chalkboard"
        case .graffiti: return "Graffiti"
        case .blockLetters3D: return "3D block letters"
        case .vintageSignPainting: return "Vintage sign painting"
        case .embossedMetal: return "Embossed metal"
        case .embroideredPatch: return "Embroidered patch"
        case .retro70s: return "Retro 70s type"
        case .logoIcon: return "Logo / icon"
        case .sticker: return "Sticker"
        case .poster: return "Poster"
        case .adultPhoto: return "Uncensored photo"
        case .adultPainting: return "Uncensored painting"
        case .adultIllustration: return "Uncensored illustration"
        }
    }

    /// Every Text style carries lettering, so it is made at no more than 1024 (`WorkSizes`): larger sizes garble it.
    public var carriesLettering: Bool { family == .text }

    /// "Painting & drawing / Watercolour", or only the section when the style has its name ("Text"): what history and
    /// PNG metadata record.
    public var recordedName: String {
        displayName.hasPrefix(group.displayName) ? displayName : "\(group.displayName) / \(displayName)"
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

/// What the user wants done: a new image, a masked object replaced or removed, an edit by instruction, the opened
/// image extended to a larger canvas (`ExtendLayout`), or made two or four times larger (Upscale). `select` is
/// click-to-select: an outline for the Replace/Remove mask, never a job (`JobError.unsupportedTask`). Raw values are
/// stored in the history and the catalog: never rename one.
public enum ImageTask: String, Codable, CaseIterable, Sendable {
    case create, replace, remove, instruct, extend, upscale, select

    /// The engine whose models do the task: Upscale and Select have their own models; everything else is FLUX.
    public var engine: ModelEngine {
        switch self {
        case .upscale: return .coreMLUpscaler
        case .select: return .coreMLSegmenter
        case .create, .replace, .remove, .instruct, .extend: return .flux2
        }
    }

    /// The kind of model work the task runs, which decides its memory peak. Remove is a Replace with a fill prompt.
    public var workKind: WorkKind {
        switch self {
        case .create: return .create
        case .replace, .remove: return .replace
        case .instruct: return .instruct
        case .extend: return .extend
        case .upscale: return .upscale
        case .select: return .select
        }
    }
}

/// The kind of model work, as measured for the catalog's memory peaks. `reference` is Create with 1–3 reference
/// images (`JobRequest.references`), which needs more memory than Create alone. `improve` is ✨ Improve prompt: the
/// text encoder alone, no image, so its one peak is recorded at side `PromptImprovement.side` (0). `extend` is the
/// masked chain over a grown canvas with the opened image as its reference (Extend spike), judged at the work canvas's
/// long side. `upscale` is the whole Upscale job; like `improve` it has no work size, so its one peak (at side 0) is
/// measured at the largest output the app allows. `select` is one click-to-select (load, encode the image, decode a
/// click): sizeless too, the encoder always sees 1024².
public enum WorkKind: String, Codable, CaseIterable, Sendable {
    case create, replace, instruct, reference, improve, extend, upscale, select
    /// Remove on LaMa (`JobRunner+Erase`): sizeless, the model always works at 800².
    case erase

    /// No work size to step down through: the one peak is at side 0.
    public var isSizeless: Bool { [.improve, .upscale, .select, .erase].contains(self) }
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
