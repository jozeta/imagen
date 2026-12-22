import Foundation

public enum PromptError: Error, Equatable {
    case empty
    case tooLong(max: Int)
}

/// Turns the user's text into the prompt the model gets: the user's words first, then the style's look.
public enum ProfilePreset {
    public static let maxPromptLength = 2000

    /// Remove ignores the user's text and the chosen style. Styles outside the Photo section fill the masked area with background
    /// that continues the image, whatever it is (a photo, a drawing), so the fill names no look of its own.
    static let removeFill = "empty background that continues the surrounding scene seamlessly, "
        + "matching the surrounding image's style, light and texture"

    /// Every Photo-section style fills with the prompt the M1 engine check measured (clean lawn under the bench). Its last
    /// words are the Standard look's, written out so the fill doesn't change if that look does.
    static let photoRemoveFill = "empty background that continues the surrounding scene seamlessly, "
        + "matching its light and texture, photograph, natural light, sharp detail"

    /// Replace works on a crop centred on the mask, so the object must be placed in the centre or the model draws it
    /// outside the mask, where it is discarded (spike "Replace recipe").
    static let replacePlacement = "in the centre of the picture, matching the surrounding scene's light and perspective"

    /// Replace never uses a style's own look: it describes the whole scene (a blurred backdrop, a colour grade,
    /// lettering), which doesn't fit an object made in a crop and blended back (Replace spike, 2026-12-22). A Photo-
    /// section style gets these photographic words (the M1 Replace recipe's, measured again in the spike) ...
    static let photoReplaceLook = "photograph, natural light, sharp detail"

    /// ... Black & white keeps a monochrome photo monochrome ...
    static let monochromeReplaceLook = "black and white photograph, natural light, sharp detail"

    /// ... and every other style the picture's own drawing (the Text style's "typography" words, or no match words,
    /// gave a cartoon a photo-real object; on a photo these words make a drawing, so Photo styles don't get them).
    static let drawnReplaceMatch = "in the same art style, line work and colours as the rest of the picture"

    /// The words that give a style its look (`Style.look`).
    static func style(for style: Style) -> String { style.look }

    /// Added to Comic and Manga / anime looks when Create has reference images: with a reference the model invented
    /// speech bubbles with gibberish lettering (post-M1 spike).
    public static let noLetteringWithReferences = "no speech bubbles, no captions, no text"

    /// Extend's prompt without the user's text: continue the scene (Extend spike, "Neutral prompt").
    static let extendScene = "One continuous, seamless image of the same scene, with consistent lighting, perspective, "
        + "colours and style throughout"

    /// Added to the user's text for Extend.
    static let extendContinuity = "one continuous seamless image, consistent lighting, perspective and colours"

    /// The longest object name Remove sends; longer names are cut.
    public static let maxRemoveTargetLength = 100

    /// `removeTarget` (Remove only): what is being removed. When given, Remove runs as an instruction on the masked crop,
    /// "remove the <target>" (the M1 engine check: 4/4 clean); when empty, the masked area is filled with background.
    /// Remove ignores the chosen style: one fill prompt for the Photo section's styles, another for the rest. Replace
    /// likewise uses only the style's section (`replaceLook`).
    /// `hasReferences` (Create with reference images) adds `noLetteringWithReferences` to Comic and Manga / anime looks.
    /// Extend takes no style (the opened image carries the look) and may have no text: then it gets `extendScene`.
    public static func styledPrompt(_ prompt: String, style chosen: Style, task: ImageTask,
                                    removeTarget: String? = nil, hasReferences: Bool = false) throws -> String {
        if task == .remove {
            if let target = removeInstructionTarget(removeTarget) { return "remove the \(target)" }
            return chosen.family == .photo ? photoRemoveFill : removeFill
        }
        let style = style(for: chosen)
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= maxPromptLength else { throw PromptError.tooLong(max: maxPromptLength) }
        switch task {
        // Upscale and Select take no text and no style: `JobRunner` never styles them.
        case .upscale, .select: throw PromptError.empty
        case .extend: return text.isEmpty ? extendScene : "\(text), \(extendContinuity)"
        case _ where text.isEmpty: throw PromptError.empty
        case .replace: return "\(text), \(replacePlacement), \(replaceLook(chosen))"
        case .create where hasReferences && (chosen.group == .comic || chosen == .mangaAnime):
            return "\(text), \(style), \(noLetteringWithReferences)"
        case .create, .instruct, .remove: return "\(text), \(style)"
        }
    }

    /// The words after Replace's placement, from the style's section only.
    static func replaceLook(_ chosen: Style) -> String {
        guard chosen.family == .photo else { return drawnReplaceMatch }
        return chosen == .blackAndWhite ? monochromeReplaceLook : photoReplaceLook
    }

    /// The trimmed object name, cut to `maxRemoveTargetLength`; nil when there is none.
    public static func removeInstructionTarget(_ target: String?) -> String? {
        let text = (target ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(maxRemoveTargetLength))
    }
}

extension Style {
    /// A Text style's look, framed so the model letters exactly what the user wrote in quotes.
    private func lettering(_ look: String) -> String {
        "the quoted text as the only lettering, without quotation marks, \(look), large legible letters, correct spelling"
    }

    /// The words that give a style its look, in concrete visual terms (medium, line, colour, light, composition). No
    /// artist, character, studio, brand or franchise names: users may type those themselves.
    var look: String {
        switch self {
        case .standard: return "photograph, natural light, sharp detail"
        case .portrait:
            return "portrait photograph, shallow depth of field, soft directional window light, natural skin texture, "
                + "softly blurred background"
        case .cinematic:
            return "cinematic film still, widescreen framing, dramatic moody lighting, teal and orange colour grade, "
                + "atmospheric haze, shallow depth of field"
        case .productShot:
            return "studio product photograph, clean seamless backdrop, softbox lighting, crisp reflections, "
                + "sharp focus, commercial catalogue look"
        case .vintageFilm:
            return "vintage 1970s film photograph, warm faded colours, visible film grain, soft contrast, "
                + "slight light leaks"
        case .blackAndWhite:
            return "black and white photograph, rich monochrome tones, deep blacks, high contrast, fine grain"
        case .cartoon: return "cartoon illustration, bold clean outlines, flat colours"
        case .mangaAnime: return "anime style illustration, clean line art, cel shading"
        case .animation3D:
            return "3D animated film still, soft global illumination, rounded stylised shapes, expressive features, "
                + "rich saturated colour"
        case .modernSuperhero:
            return "modern superhero comic book art, dynamic heroic pose, clean confident inked outlines, "
                + "vibrant digital colouring with gradients and highlights, dramatic action lighting"
        case .darkAntihero:
            return "1990s dark antihero comic book art, heavy black shadows, gritty crosshatched ink detail, "
                + "dramatic rim lighting, flowing tattered cape and chains, dark saturated palette, "
                + "dynamic low-angle pose"
        case .silverAge:
            return "1960s comic book art, bold simple ink outlines, flat bright primary colours, "
                + "halftone dot shading, printed newsprint paper texture"
        case .noirGraphicNovel:
            return "noir graphic novel art, stark black and white ink, heavy solid black shadows, "
                + "high contrast chiaroscuro, hard light through rain"
        case .ligneClaire:
            return "ligne claire comic art, clear uniform ink outlines of equal weight, flat even colours, "
                + "no hatching, detailed clean backgrounds"
        case .indieComics:
            return "indie comic art, hand-drawn expressive ink lines, limited muted colour palette, "
                + "risograph print texture, quirky simplified shapes"
        case .art: return "fine art painting, expressive brushwork"
        case .watercolour:
            return "watercolour painting on textured paper, soft translucent washes, colours bleeding at the edges, "
                + "white paper showing through, loose brushstrokes"
        case .oilPainting:
            return "oil painting on canvas, thick impasto brushstrokes, rich layered colour, visible canvas texture, "
                + "classical lighting"
        case .pencilSketch:
            return "graphite pencil sketch on white paper, hand-drawn hatching and shading, loose construction lines, "
                + "monochrome grey"
        case .lineArt:
            return "clean black line art on a white background, uniform ink outlines, no shading, no colour fill"
        case .pixelArt:
            return "retro 8-bit pixel art, very coarse pixel grid with each pixel a big visible square block, "
                + "simple shapes made of few pixels, flat colour areas from a limited 16-colour palette, "
                + "stair-stepped outlines, no anti-aliasing, no smooth gradients, no fine detail, old video game screen"
        case .isometric:
            return "isometric 3D illustration, viewed from above at an isometric angle, clean geometry, "
                + "soft shadows, miniature diorama"
        case .lowPoly:
            return "low poly 3D render, flat shaded faceted polygons, simple geometric shapes, soft gradient lighting"
        case .logoIcon:
            return "minimal flat vector logo icon, simple bold geometric shapes, two or three solid colours, "
                + "centred on a plain background"
        case .sticker:
            return "die-cut sticker design, bold outlines, thick white border around the subject, "
                + "flat vibrant colours, plain background"
        case .poster:
            return "graphic poster design, strong bold composition, large clean legible typography, "
                + "limited colour palette, screen print texture"
        case .conceptArt:
            return "digital concept art, painterly environment design, dramatic scale and atmosphere, "
                + "cinematic lighting, detailed matte painting"
        case .text: return "clean legible typography, correct spelling"
        // Adult (Z-Image): every look asks for adults over 25 (design 2026-12-22-adult-mode).
        case .adultPhoto:
            return "photograph of adults over 25, tasteful nude or erotic art, natural light, sharp detail"
        case .adultPainting:
            return "oil painting of adults over 25, fine art nude, painterly brushwork, warm light"
        case .adultIllustration:
            return "illustration of adults over 25, mature figures, clean line art, soft colours"
        case .cleanTypography:
            return lettering("minimal typographic design, crisp clean sans-serif letterforms, even letter spacing, "
                + "solid dark text on a plain light background, centred, no decoration")
        case .neonSign:
            return lettering("glowing neon sign, bright tube lettering with a soft coloured glow, mounted on a dark "
                + "brick wall at night, faint reflections")
        case .handLettered:
            return lettering("hand-lettered flowing script, smooth connected brush-pen strokes, elegant swashes, "
                + "ink on cream paper")
        case .chalkboard:
            return lettering("white and coloured chalk lettering on a dark green chalkboard, hand-drawn letters, "
                + "dusty chalk texture, simple chalk flourishes")
        case .graffiti:
            return lettering("colourful spray paint graffiti lettering on a city wall, bold outlined letters, "
                + "highlights and drop shadow, paint drips")
        case .blockLetters3D:
            return lettering("big bold 3D block letters, extruded glossy letterforms, soft studio lighting, "
                + "long shadows, plain background")
        case .vintageSignPainting:
            return lettering("vintage hand-painted shop sign, traditional sign painter lettering, gold leaf letters "
                + "with outlines and shading, weathered painted wood")
        case .embossedMetal:
            return lettering("embossed brushed metal lettering, raised chrome letters, bevelled edges, "
                + "reflective highlights, dark metal plate")
        case .embroideredPatch:
            return lettering("embroidered fabric patch with stitched lettering, raised satin-stitch thread letters, "
                + "merrowed border, visible thread texture")
        case .retro70s:
            return lettering("retro 1970s type, chunky rounded letterforms, warm orange, mustard and brown stripes, "
                + "groovy layered outlines, faded print texture")
        }
    }
}
