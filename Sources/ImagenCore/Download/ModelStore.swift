import Foundation

/// Where downloaded model files live and which components count as installed.
///
/// Each component installs under `<root>/<installPath>/`, each file at `<root>/<installPath>/<installRelativePath>`,
/// as the engine spike's "How the app feeds the package" section lays it out. A download in progress is a
/// `<file>.partial` next to its final place. A component is installed only when its `.imagen-complete` marker holds the
/// catalog revision **and** every file is in place at its catalog size, so a partial or unverified file never counts.
public struct ModelStore: Sendable {
    public static let markerName = ".imagen-complete"
    static let partialSuffix = ".partial"

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// `~/Library/Application Support/imagen/Models`.
    public static var defaultRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("imagen/Models", isDirectory: true)
    }

    /// `root + installPath`. A component built outside a validated catalog can't point outside the root.
    public func directory(for component: ModelComponent) -> URL {
        let directory = root.appendingPathComponent(component.installPath, isDirectory: true)
        precondition(Self.isContained(directory, in: root), "A model component's folder must be inside the models root")
        return directory
    }

    func fileURL(_ file: ModelFile, of component: ModelComponent) -> URL {
        directory(for: component).appendingPathComponent(file.installRelativePath, isDirectory: false)
    }

    func partialURL(_ file: ModelFile, of component: ModelComponent) -> URL {
        directory(for: component).appendingPathComponent(file.installRelativePath + Self.partialSuffix, isDirectory: false)
    }

    func markerURL(of component: ModelComponent) -> URL {
        directory(for: component).appendingPathComponent(Self.markerName, isDirectory: false)
    }

    public func isInstalled(_ component: ModelComponent) -> Bool {
        guard let data = try? Data(contentsOf: markerURL(of: component)),
              String(bytes: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == component.revision
        else { return false }
        return component.files.allSatisfy { Self.regularFileSize(at: fileURL($0, of: component)) == $0.size }
    }

    public func isInstalled(_ variant: ModelVariant, in catalog: ModelCatalog) -> Bool {
        let components = catalog.components(of: variant)
        return !components.isEmpty && components.allSatisfy(isInstalled)
    }

    /// The catalog's variants that are fully installed, in catalog order.
    public func installedVariants(in catalog: ModelCatalog) -> [ModelVariant] {
        catalog.variants.filter { isInstalled($0, in: catalog) }
    }

    /// Bytes on disk of the variant's installed components (shared components count in full).
    public func installedSize(_ variant: ModelVariant, in catalog: ModelCatalog) -> Int64 {
        catalog.components(of: variant).filter(isInstalled).flatMap(\.files).reduce(0) { $0 + $1.size }
    }

    /// Bytes still to download for the variant: its components that aren't installed, less the bytes their `.partial`
    /// files already hold (a download resumes from them) and files already in place (kept if they verify).
    public func bytesToDownload(_ variant: ModelVariant, in catalog: ModelCatalog) -> Int64 {
        catalog.components(of: variant).filter { !isInstalled($0) }
            .flatMap { component in component.files.map { remainingBytes($0, of: component) } }
            .reduce(0, +)
    }

    /// A partial file larger than the file is started again, so it counts in full.
    func remainingBytes(_ file: ModelFile, of component: ModelComponent) -> Int64 {
        if Self.regularFileSize(at: fileURL(file, of: component)) == file.size { return 0 }
        guard let partial = Self.regularFileSize(at: partialURL(file, of: component)),
              partial <= file.size else { return file.size }
        return file.size - partial
    }

    /// Bytes `delete` would free: the variant's installed components that no other installed variant uses.
    public func freedSize(_ variant: ModelVariant, in catalog: ModelCatalog) -> Int64 {
        let shared = sharedComponentIDs(of: variant, in: catalog)
        return catalog.components(of: variant).filter { !shared.contains($0.id) && isInstalled($0) }
            .flatMap(\.files).reduce(0) { $0 + $1.size }
    }

    /// Removes the variant's components that no other installed variant uses, partial files included.
    public func delete(_ variant: ModelVariant, in catalog: ModelCatalog) throws {
        let keep = sharedComponentIDs(of: variant, in: catalog)
        for component in catalog.components(of: variant) where !keep.contains(component.id) {
            let dir = directory(for: component)
            if FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.removeItem(at: dir)
            }
        }
    }

    /// The components other installed variants use.
    private func sharedComponentIDs(of variant: ModelVariant, in catalog: ModelCatalog) -> Set<String> {
        Set(catalog.variants.filter { $0.id != variant.id && isInstalled($0, in: catalog) }.flatMap(\.componentIDs))
    }

    /// Whether `url` lies strictly inside `root`, after resolving `.` and `..` (symbolic links are not resolved).
    /// Resolved by the path's text alone: Foundation's standardizing also drops a leading `/private`, but only from
    /// paths that exist, which would make a folder not made yet look outside a root under `/private`.
    static func isContained(_ url: URL, in root: URL) -> Bool {
        let rootParts = lexicalComponents(root)
        let parts = lexicalComponents(url)
        return parts.count > rootParts.count && Array(parts.prefix(rootParts.count)) == rootParts
    }

    /// The absolute path's components with `.` removed and `..` applied (never above `/`).
    private static func lexicalComponents(_ url: URL) -> [String] {
        var parts: [String] = []
        for part in url.absoluteURL.pathComponents {
            switch part {
            case ".": continue
            case "..": if parts.count > 1 { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return parts
    }

    /// The size of a regular file (symbolic links are not followed), or nil.
    static func regularFileSize(at url: URL) -> Int64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber else { return nil }
        return size.int64Value
    }
}
