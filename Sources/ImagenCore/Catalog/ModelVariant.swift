import Foundation

public struct ModelVariant: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var quantization: Quantization
    public var licence: String
    public var licenceURL: URL
    public var componentIDs: [String]
    public var peaks: [PeakMemory]
    public var defaultSteps: Int
    public var tasks: Set<ImageTask>
    /// The model's files download only for a signed-in Hugging Face account that accepted the model's terms (a gated
    /// repo). Absent means no.
    public var needsAccount: Bool? = nil // swiftlint:disable:this implicit_optional_initialization
    /// The code that runs it; absent in the catalog means FLUX (`ModelVariant.init(from:)`).
    public var engine: ModelEngine = .flux2
    /// A credit line for About ("© 2021 Xintao Wang"), when the licence asks for one.
    public var copyright: String? = nil // swiftlint:disable:this implicit_optional_initialization
    /// The catalog's `family`; absent means Klein 4B. Read `family`.
    public var declaredFamily: ModelFamily? = nil // swiftlint:disable:this implicit_optional_initialization
    /// The catalog's `provisionalPeaks`: the peaks are estimates, not yet measured on a Mac. Read `hasProvisionalPeaks`.
    public var provisionalPeaks: Bool? = nil // swiftlint:disable:this implicit_optional_initialization
    /// The catalog's `adult`: the model runs Adult styles only (Z-Image), never others. Read `isAdult`.
    public var adult: Bool? = nil // swiftlint:disable:this implicit_optional_initialization
    /// Good / Better / Best next to the models that do the same job; the app prefers the best that fits.
    public var quality: ModelQuality? = nil // swiftlint:disable:this implicit_optional_initialization
    /// Z-Image only: classifier-free guidance (Base 4); absent means none (Turbo, distilled to run without it).
    public var guidance: Double? = nil // swiftlint:disable:this implicit_optional_initialization
    /// The catalog's `photoOnly`: an Uncensored model used for Uncensored photo only (a photo-look fine-tune).
    public var photoOnly: Bool? = nil // swiftlint:disable:this implicit_optional_initialization

    enum CodingKeys: String, CodingKey {
        case id, displayName, quantization, licence, licenceURL, componentIDs, peaks, defaultSteps, tasks, needsAccount
        case engine, copyright
        case declaredFamily = "family"
        case provisionalPeaks, adult, quality, guidance, photoOnly
    }

    /// The FLUX.2 model this variant runs (FLUX variants only).
    public var family: ModelFamily { declaredFamily ?? .klein4B }

    /// Its peaks are a conservative estimate (Settings → Models says "Memory estimated"), to be replaced by measured ones.
    public var hasProvisionalPeaks: Bool { provisionalPeaks ?? false }

    /// Runs Adult styles only (and only it does): Z-Image.
    public var isAdult: Bool { adult ?? false }

    /// Used for Uncensored photo only.
    public var isPhotoOnly: Bool { photoOnly ?? false }

    /// The measured peak, or nil when this size was never measured (the memory guard treats that as "doesn't fit").
    public func peak(kind: WorkKind, side: Int) -> Int64? {
        peaks.first { $0.kind == kind && $0.side == side }?.bytes
    }

    public func requirePeak(kind: WorkKind, side: Int) throws -> Int64 {
        guard let bytes = peak(kind: kind, side: side) else {
            throw CatalogError.missingPeak("\(id)/\(kind.rawValue)/\(side)")
        }
        return bytes
    }
}

extension ModelVariant {
    /// Decodes a catalog entry; one without `engine` (every entry before the upscaler) is a FLUX variant.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        displayName = try values.decode(String.self, forKey: .displayName)
        quantization = try values.decode(Quantization.self, forKey: .quantization)
        licence = try values.decode(String.self, forKey: .licence)
        licenceURL = try values.decode(URL.self, forKey: .licenceURL)
        componentIDs = try values.decode([String].self, forKey: .componentIDs)
        peaks = try values.decode([PeakMemory].self, forKey: .peaks)
        defaultSteps = try values.decode(Int.self, forKey: .defaultSteps)
        tasks = try values.decode(Set<ImageTask>.self, forKey: .tasks)
        needsAccount = try values.decodeIfPresent(Bool.self, forKey: .needsAccount)
        engine = try values.decodeIfPresent(ModelEngine.self, forKey: .engine) ?? .flux2
        copyright = try values.decodeIfPresent(String.self, forKey: .copyright)
        declaredFamily = try values.decodeIfPresent(ModelFamily.self, forKey: .declaredFamily)
        provisionalPeaks = try values.decodeIfPresent(Bool.self, forKey: .provisionalPeaks)
        adult = try values.decodeIfPresent(Bool.self, forKey: .adult)
        quality = try values.decodeIfPresent(ModelQuality.self, forKey: .quality)
        guidance = try values.decodeIfPresent(Double.self, forKey: .guidance)
        photoOnly = try values.decodeIfPresent(Bool.self, forKey: .photoOnly)
    }
}
