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

    /// Where the file goes, relative to its component's `installPath`.
    public var installRelativePath: String { installName ?? path }
}

public enum ComponentRole: String, Codable, Sendable {
    case transformer, vae, textEncoder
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
}

/// The measured peak memory footprint of one kind of work at one square side.
public struct PeakMemory: Codable, Equatable, Sendable {
    public var kind: WorkKind
    public var side: Int
    public var bytes: Int64
}

public enum Quantization: String, Codable, Sendable {
    // swiftlint:disable:next identifier_name
    case q4, q8, bf16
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
    /// The catalog's `family`; absent means Klein 4B. Read `family`.
    public var declaredFamily: ModelFamily? = nil // swiftlint:disable:this implicit_optional_initialization
    /// The catalog's `provisionalPeaks`: the peaks are estimates, not yet measured on a Mac. Read `hasProvisionalPeaks`.
    public var provisionalPeaks: Bool? = nil // swiftlint:disable:this implicit_optional_initialization

    enum CodingKeys: String, CodingKey {
        case id, displayName, quantization, licence, licenceURL, componentIDs, peaks, defaultSteps, tasks, needsAccount
        case declaredFamily = "family"
        case provisionalPeaks
    }

    /// The FLUX.2 model this variant runs.
    public var family: ModelFamily { declaredFamily ?? .klein4B }

    /// Its peaks are a conservative estimate (Settings → Models says "Memory estimated"), to be replaced by measured ones.
    public var hasProvisionalPeaks: Bool { provisionalPeaks ?? false }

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
    /// Two files of a component install to the same place (the component's ID).
    case duplicateInstallFile(String)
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

    /// Bytes to download for the variant from nothing; a component listed twice counts once.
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
            try validate(variant, componentIDs: componentIDs)
        }
    }

    private static func validate(_ component: ModelComponent) throws {
        guard isOwnerAndName(component.repo) else { throw CatalogError.invalidRepo(component.repo) }
        guard isLowerHex(component.revision, length: 40) else { throw CatalogError.invalidRevision(component.revision) }
        try requireSafePath(component.installPath)
        guard !component.files.isEmpty else { throw CatalogError.incomplete(component.id) }
        var installed = Set<String>()
        for file in component.files {
            guard installed.insert(file.installRelativePath).inserted else {
                throw CatalogError.duplicateInstallFile(component.id)
            }
            guard isLowerHex(file.sha256, length: 64) else { throw CatalogError.invalidHash(file.sha256) }
            guard file.size > 0 else { throw CatalogError.malformed }
            try requireSafePath(file.path)
            if let installName = file.installName { try requireSafePath(installName) }
        }
    }

    private static func validate(_ variant: ModelVariant, componentIDs: Set<String>) throws {
        guard !variant.componentIDs.isEmpty, !variant.tasks.isEmpty, variant.defaultSteps > 0 else {
            throw CatalogError.incomplete(variant.id)
        }
        for id in variant.componentIDs where !componentIDs.contains(id) {
            throw CatalogError.unknownComponent(id)
        }
        var cells = Set<String>()
        for peak in variant.peaks {
            // Improve makes no image: its one peak is at side 0, and only its.
            let sideIsValid = peak.kind == .improve ? peak.side == PromptImprovement.side : peak.side > 0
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
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw CatalogError.unsafePath(path)
        }
    }
}
