import Foundation

/// One file of a component, pinned by size and SHA-256.
///
/// `path` is the file's path in the Hugging Face repo, used for the download URL
/// (`https://huggingface.co/<repo>/resolve/<revision>/<path>`). The file is installed at
/// `<models root>/<component installPath>/<installName ?? path>`: `installName` is set when the package expects the
/// file somewhere else than the repo has it (the VAE's `vae/config.json` goes to `<installPath>/config.json`).
public struct ModelFile: Codable, Equatable, Sendable {
    public var path: String
    public var size: Int64
    public var sha256: String
    public var installName: String?
    /// For a `.zip` file: the files it holds, pinned like downloaded ones. Their `path` is relative to the component's
    /// folder and every one lies under one top folder (`RealESRGAN-x4plus.mlpackage/…`), which the unpacker moves into
    /// place whole. The zip itself stays beside it.
    public var unpack: [ModelFile]?

    /// Where the file goes, relative to its component's `installPath`.
    public var installRelativePath: String { installName ?? path }

    /// The folder an archive unpacks to (the first component of its inner paths); nil for a file that isn't unpacked.
    public var unpackTopFolder: String? {
        unpack?.first.flatMap { $0.path.split(separator: "/").first.map(String.init) }
    }
}

/// What a component is to its engine. FLUX uses the first three, the Core ML upscaler only `upscaler`, the Core ML
/// segmenter only `segmenter`.
public enum ComponentRole: String, Codable, Sendable {
    case transformer, vae, textEncoder, upscaler, segmenter
}

/// A set of files from one Hugging Face repo at a pinned commit. Variants share components.
public struct ModelComponent: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var role: ComponentRole
    public var repo: String
    public var revision: String
    /// Folder relative to the models root, as the spike's "How the app feeds the package" section lays it out.
    public var installPath: String
    public var files: [ModelFile]

    /// Every file that must be in place for the component to be installed: the downloaded ones, then each archive's
    /// unpacked files. The marker stamps them all; downloads count only `files`.
    public var installedFiles: [ModelFile] {
        files + files.flatMap { $0.unpack ?? [] }
    }
}

/// The measured peak memory footprint of one kind of work at one square side.
public struct PeakMemory: Codable, Equatable, Sendable {
    public var kind: WorkKind
    public var side: Int
    public var bytes: Int64
}

public enum Quantization: String, Codable, Sendable {
    // swiftlint:disable:next identifier_name
    case q4, q8, bf16, fp16
}

/// The code that runs a variant. Raw values are stored in the catalog: never rename one.
public enum ModelEngine: String, Codable, Sendable {
    /// FLUX.2 on MLX (`ImagenEngineMLX`): every task but Upscale.
    case flux2
    /// A fixed-shape image upscaler on Core ML (`ImagenEngineCoreML`).
    case coreMLUpscaler = "coreml-upscaler"
    /// A click-to-select segmenter (SAM 2.1) on Core ML (`ImagenEngineCoreML`).
    case coreMLSegmenter = "coreml-segmenter"
    /// Z-Image Turbo on MLX (`ImagenEngineZImage`): Generate Image with Adult styles only, from text alone.
    case zImage = "zimage"

    /// Runs on Core ML: one pass (steps 1) from exactly one component.
    public var isCoreML: Bool { self == .coreMLUpscaler || self == .coreMLSegmenter }

    /// The quantizations its variants may have.
    var quantizations: Set<Quantization> {
        switch self {
        case .flux2: return [.q4, .q8, .bf16]
        case .zImage: return [.q4, .q8, .bf16]
        case .coreMLUpscaler, .coreMLSegmenter: return [.fp16]
        }
    }

    /// The component roles its variants may use.
    var roles: Set<ComponentRole> {
        switch self {
        case .flux2: return [.transformer, .vae, .textEncoder]
        // One snapshot folder holds the DiT, VAE, text encoder, tokenizer and scheduler, as the core loads it.
        case .zImage: return [.transformer]
        case .coreMLUpscaler: return [.upscaler]
        case .coreMLSegmenter: return [.segmenter]
        }
    }
}

/// Which FLUX.2 model a variant runs: it decides the package's model and its Qwen3 text encoder size.
public enum ModelFamily: String, Codable, Sendable {
    /// FLUX.2 Klein 4B with Qwen3-4B (Apache-2.0).
    case klein4B
    /// FLUX.2 Klein 9B with Qwen3-8B (FLUX Non-Commercial, gated).
    case klein9B
}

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

    enum CodingKeys: String, CodingKey {
        case id, displayName, quantization, licence, licenceURL, componentIDs, peaks, defaultSteps, tasks, needsAccount
        case engine, copyright
        case declaredFamily = "family"
        case provisionalPeaks, adult, quality
    }

    /// The FLUX.2 model this variant runs (FLUX variants only).
    public var family: ModelFamily { declaredFamily ?? .klein4B }

    /// Its peaks are a conservative estimate (Settings → Models says "Memory estimated"), to be replaced by measured ones.
    public var hasProvisionalPeaks: Bool { provisionalPeaks ?? false }

    /// Runs Adult styles only (and only it does): Z-Image.
    public var isAdult: Bool { adult ?? false }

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
    }
}

public enum CatalogError: Error, Equatable {
    case malformed
    case invalidRevision(String)
    case invalidHash(String)
    case unsafePath(String)
    case duplicateID(String)
    case unknownComponent(String)
    case missingPeak(String)
    /// A component's `repo` is not `owner/name`.
    case invalidRepo(String)
    /// A component without files, or a variant without components or tasks, or with no steps (the ID).
    case incomplete(String)
    /// Two components install to the same folder, or one inside the other (the later component's ID).
    case overlappingInstallPath(String)
    /// Two files of a component install to the same place, or a downloaded file lies where an archive unpacks (the
    /// component's ID).
    case duplicateInstallFile(String)
    /// A variant lists a task another engine runs, or a quantization, step count or component its engine can't use
    /// (the variant's ID).
    case wrongEngine(String)
    /// `unpack` on a file that isn't a `.zip`, an empty or nested list, an inner `installName`, or inner files not under
    /// one top folder (the archive's path).
    case badArchive(String)
}

/// The models the app can download. It ships inside the app (`Resources/catalog.json`) and is never fetched.
public struct ModelCatalog: Sendable {
    public let components: [ModelComponent]
    public let variants: [ModelVariant]

    /// Validates everything a download or install relies on: pinned 40-hex revisions, 64-hex SHA-256 hashes,
    /// relative paths without `..`, `owner/name` repos, unique IDs, install folders that neither repeat nor nest, files
    /// that install to different places, components with files, and variants with components, tasks and steps that only
    /// list known components.
    public init(components: [ModelComponent], variants: [ModelVariant]) throws {
        try Self.validate(components: components, variants: variants)
        self.components = components
        self.variants = variants
    }

    /// Tests: a catalog with the bundled components and the given variants, still fully validated.
    init(variants: [ModelVariant]) throws {
        try self.init(components: Self.bundled.components, variants: variants)
    }

    public static func decode(_ data: Data) throws -> ModelCatalog {
        struct File: Decodable {
            var components: [ModelComponent]
            var variants: [ModelVariant]
        }
        let file: File
        do {
            file = try JSONDecoder().decode(File.self, from: data)
        } catch {
            throw CatalogError.malformed
        }
        return try ModelCatalog(components: file.components, variants: file.variants)
    }

    public static let bundled: ModelCatalog = {
        guard let url = Bundle.module.url(forResource: "catalog", withExtension: "json") else {
            preconditionFailure("The bundled catalog.json is missing")
        }
        do {
            return try decode(Data(contentsOf: url))
        } catch {
            preconditionFailure("The bundled catalog.json is invalid: \(error)")
        }
    }()

    public func variant(id: String) -> ModelVariant? {
        variants.first { $0.id == id }
    }

    /// The variant's components in catalog order of first mention, each once.
    public func components(of variant: ModelVariant) -> [ModelComponent] {
        var seen = Set<String>()
        return variant.componentIDs.compactMap { id in
            guard seen.insert(id).inserted else { return nil }
            return components.first { $0.id == id }
        }
    }

    /// Bytes to download for the variant from nothing (archives once, not what they unpack to); a component listed twice
    /// counts once.
    public func downloadSize(of variant: ModelVariant) -> Int64 {
        components(of: variant).flatMap(\.files).reduce(0) { $0 + $1.size }
    }

    // MARK: - Validation

    private static func validate(components: [ModelComponent], variants: [ModelVariant]) throws {
        var componentIDs = Set<String>()
        var installFolders: [[Substring]] = []
        for component in components {
            guard componentIDs.insert(component.id).inserted else { throw CatalogError.duplicateID(component.id) }
            try validate(component)
            // Folders compare by path segments, so `a/b` and `a/b-vae` are apart while `a/b` and `a/b/c` are nested.
            let folder = component.installPath.split(separator: "/")
            for other in installFolders where other.starts(with: folder) || folder.starts(with: other) {
                throw CatalogError.overlappingInstallPath(component.id)
            }
            installFolders.append(folder)
        }
        var variantIDs = Set<String>()
        for variant in variants {
            guard variantIDs.insert(variant.id).inserted else { throw CatalogError.duplicateID(variant.id) }
            try validate(variant, componentIDs: componentIDs, components: components)
        }
    }

    private static func validate(_ component: ModelComponent) throws {
        guard isOwnerAndName(component.repo) else { throw CatalogError.invalidRepo(component.repo) }
        guard isLowerHex(component.revision, length: 40) else { throw CatalogError.invalidRevision(component.revision) }
        try requireSafePath(component.installPath)
        guard !component.files.isEmpty else { throw CatalogError.incomplete(component.id) }
        for file in component.files { try validate(archive: file) }
        var installed = Set<String>()
        for file in component.installedFiles {
            guard installed.insert(file.installRelativePath).inserted else {
                throw CatalogError.duplicateInstallFile(component.id)
            }
            guard isLowerHex(file.sha256, length: 64) else { throw CatalogError.invalidHash(file.sha256) }
            guard file.size > 0 else { throw CatalogError.malformed }
            try requireSafePath(file.path)
            if let installName = file.installName { try requireSafePath(installName) }
        }
        try requireArchiveFoldersApart(component)
    }

    /// An archive's top folder is replaced whole when it unpacks: no downloaded file may live in it or be it.
    private static func requireArchiveFoldersApart(_ component: ModelComponent) throws {
        let tops = Set(component.files.compactMap(\.unpackTopFolder))
        for file in component.files {
            let path = file.installRelativePath
            if tops.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                throw CatalogError.duplicateInstallFile(component.id)
            }
        }
    }

    /// `unpack` only on a `.zip`, one level deep, with files under one top folder that isn't hidden.
    private static func validate(archive file: ModelFile) throws {
        guard let inner = file.unpack else { return }
        let name = file.installRelativePath
        guard name.hasSuffix(".zip"), !inner.isEmpty,
              inner.allSatisfy({ $0.unpack == nil && $0.installName == nil }) else {
            throw CatalogError.badArchive(name)
        }
        for entry in inner { try requireSafePath(entry.path) }
        let parts = inner.map { $0.path.split(separator: "/") }
        guard let top = parts.first?.first, !top.hasPrefix("."),
              parts.allSatisfy({ $0.count >= 2 && $0.first == top }) else {
            throw CatalogError.badArchive(name)
        }
    }

    /// FLUX variants run FLUX tasks with q4/q8/bf16 weights and FLUX parts; the upscaler runs Upscale alone and the
    /// segmenter Select alone, each (every Core ML engine) in one pass from exactly one fp16 component of its own role.
    /// Z-Image is adult and runs Generate Image alone (Adult styles), and no other engine is adult.
    private static func validateEngine(of variant: ModelVariant, components: [ModelComponent]) throws {
        let engine = variant.engine
        let roles = variant.componentIDs.compactMap { id in components.first { $0.id == id }?.role }
        let tasksFit = engine == .zImage ? variant.tasks == [.create] : variant.tasks.allSatisfy { $0.engine == engine }
        var fits = tasksFit && variant.isAdult == (engine == .zImage) && engine.quantizations.contains(variant.quantization)
            && roles.allSatisfy { engine.roles.contains($0) }
        if engine.isCoreML { fits = fits && variant.defaultSteps == 1 && Set(variant.componentIDs).count == 1 }
        guard fits else { throw CatalogError.wrongEngine(variant.id) }
    }

    private static func validate(_ variant: ModelVariant, componentIDs: Set<String>,
                                 components: [ModelComponent]) throws {
        guard !variant.componentIDs.isEmpty, !variant.tasks.isEmpty, variant.defaultSteps > 0 else {
            throw CatalogError.incomplete(variant.id)
        }
        for id in variant.componentIDs where !componentIDs.contains(id) {
            throw CatalogError.unknownComponent(id)
        }
        try validateEngine(of: variant, components: components)
        var cells = Set<String>()
        for peak in variant.peaks {
            // Improve, Upscale and Select have no work size: their one peak is at side 0, and only theirs.
            let sideIsValid = peak.kind.isSizeless ? peak.side == 0 : peak.side > 0
            guard sideIsValid, peak.bytes > 0, cells.insert("\(peak.kind.rawValue)/\(peak.side)").inserted else {
                throw CatalogError.malformed
            }
        }
    }

    private static func isLowerHex(_ value: String, length: Int) -> Bool {
        value.utf8.count == length && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// `owner/name`: exactly one slash, both parts non-empty, no whitespace, no `.` or `..`.
    private static func isOwnerAndName(_ repo: String) -> Bool {
        let parts = repo.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0 != "." }
            && !repo.contains("..") && !repo.contains { $0.isWhitespace }
    }

    /// A path inside the models root: relative, non-empty, and with no empty, `.` or `..` component.
    private static func requireSafePath(_ path: String) throws {
        // Bytes, not Characters: a combining mark after "/" or "\\" makes one Character of it, which a Character split
        // or `contains` would miss, while the file system still sees the separator.
        let bytes = Array(path.utf8)
        let parts = bytes.split(separator: 0x2F, omittingEmptySubsequences: false)
        guard !bytes.isEmpty, bytes.first != 0x2F, !bytes.contains(0x5C),
              parts.allSatisfy({ !$0.isEmpty && !$0.elementsEqual([0x2E]) && !$0.elementsEqual([0x2E, 0x2E]) }) else {
            throw CatalogError.unsafePath(path)
        }
    }
}
