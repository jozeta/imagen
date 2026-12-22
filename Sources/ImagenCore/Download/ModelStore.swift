import Foundation

/// Where downloaded model files live and which components count as installed.
///
/// Each component installs under `<root>/<installPath>/`, each file at `<root>/<installPath>/<installRelativePath>`,
/// as the engine spike's "How the app feeds the package" section lays it out. A download in progress is a
/// `<file>.partial` next to its final place. A component is installed only when its `.imagen-complete` marker holds the
/// catalog revision and a verified stamp (each file's size and modification date when its SHA-256 last matched), and
/// every file is in place at its catalog size with that same size and date. "Every file" is `installedFiles`: a model
/// zip and the files it unpacked to (`Unpacker`). A partial file never counts, and a file
/// that changed since it was hashed counts only after `ModelCheck` hashes it again. Markers from earlier versions (the
/// bare revision, no stamp) and folders adopted from elsewhere are checked the same way, once.
public struct ModelStore: Sendable {
    /// Whether a component can be used, needs hashing first, or needs downloading.
    public enum ComponentState: Equatable, Sendable {
        /// Marker, revision and stamp match the files on disk.
        case installed
        /// Every file is in place at its size under a marker of this revision, but without a matching stamp: the files
        /// are hashed (`ModelCheck`) before they count.
        case unchecked
        /// Not downloaded, partly downloaded, another revision, or a file failed its check.
        case missing
    }

    /// A file's size and modification date when its SHA-256 last matched.
    struct Stamp: Codable, Equatable {
        var size: Int64
        /// Seconds since 2001-01-01 (`Date.timeIntervalSinceReferenceDate`).
        var modified: Double
    }

    /// The marker's contents: the revision, and each file's stamp, by `installRelativePath`.
    struct Marker: Codable, Equatable {
        var revision: String
        var files: [String: Stamp]
    }

    public static let markerName = ".imagen-complete"
    /// The stamps of files whose SHA-256 failed `ModelCheck`, by `installRelativePath`: they are downloaded again in
    /// full (`remainingBytes`) until replaced.
    public static let failedName = ".imagen-failed"
    public static let partialSuffix = ".partial"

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

    func failedURL(of component: ModelComponent) -> URL {
        directory(for: component).appendingPathComponent(Self.failedName, isDirectory: false)
    }

    /// Records the files whose hash failed, with the stamp they had when hashed.
    func recordFailed(_ stamps: [String: Stamp], for component: ModelComponent) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(stamps).write(to: failedURL(of: component), options: .atomic)
    }

    /// The file is the one whose hash failed: same size and date as when `ModelCheck` hashed it.
    func failedHash(_ file: ModelFile, of component: ModelComponent) -> Bool {
        guard let data = try? Data(contentsOf: failedURL(of: component)),
              let failed = try? JSONDecoder().decode([String: Stamp].self, from: data),
              let stamp = failed[file.installRelativePath] else { return false }
        return Self.stamp(at: fileURL(file, of: component)) == stamp
    }

    public func isInstalled(_ component: ModelComponent) -> Bool {
        state(of: component) == .installed
    }

    public func state(of component: ModelComponent) -> ComponentState {
        guard let data = try? Data(contentsOf: markerURL(of: component)) else { return .missing }
        let marker = try? JSONDecoder().decode(Marker.self, from: data)
        let revision = marker?.revision
            ?? String(bytes: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard revision == component.revision else { return .missing }
        var stamped = marker != nil
        for file in component.installedFiles {
            guard let stamp = Self.stamp(at: fileURL(file, of: component)), stamp.size == file.size else { return .missing }
            if marker?.files[file.installRelativePath] != stamp { stamped = false }
        }
        return stamped ? .installed : .unchecked
    }

    /// The variant's components that are in place but must be hashed before they count.
    public func uncheckedComponents(of variant: ModelVariant, in catalog: ModelCatalog) -> [ModelComponent] {
        catalog.components(of: variant).filter { state(of: $0) == .unchecked }
    }

    /// Every component of the catalog that is in place but must be hashed before it counts.
    public func uncheckedComponents(in catalog: ModelCatalog) -> [ModelComponent] {
        catalog.components.filter { state(of: $0) == .unchecked }
    }

    /// Writes the component's marker with each file's current size and modification date. Call it only right after
    /// every file's SHA-256 matched (a download, or `ModelCheck`).
    func writeVerifiedMarker(for component: ModelComponent) throws {
        try writeMarker(for: component, stamps: currentStamps(of: component))
    }

    /// Each installed file's size and modification date now (an archive's unpacked files too); nil if one isn't a
    /// regular file.
    func currentStamps(of component: ModelComponent) -> [String: Stamp]? {
        var stamps: [String: Stamp] = [:]
        for file in component.installedFiles {
            guard let stamp = Self.stamp(at: fileURL(file, of: component)) else { return nil }
            stamps[file.installRelativePath] = stamp
        }
        return stamps
    }

    func writeMarker(for component: ModelComponent, stamps: [String: Stamp]?) throws {
        guard let stamps else { throw CocoaError(.fileNoSuchFile) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Marker(revision: component.revision, files: stamps))
        try data.write(to: markerURL(of: component), options: .atomic)
        try? FileManager.default.removeItem(at: failedURL(of: component))
    }

    /// The size and modification date of a regular file (symbolic links are not followed), or nil.
    static func stamp(at url: URL) -> Stamp? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date else { return nil }
        return Stamp(size: size.int64Value, modified: modified.timeIntervalSinceReferenceDate)
    }

    public func isInstalled(_ variant: ModelVariant, in catalog: ModelCatalog) -> Bool {
        let components = catalog.components(of: variant)
        return !components.isEmpty && components.allSatisfy(isInstalled)
    }

    /// Every component of the variant is installed or in place waiting for its check (`unchecked`).
    public func isPresent(_ variant: ModelVariant, in catalog: ModelCatalog) -> Bool {
        let components = catalog.components(of: variant)
        return !components.isEmpty && components.allSatisfy { state(of: $0) != .missing }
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

    /// A partial file larger than the file is started again, and a file in place whose hash failed is replaced, so
    /// both count in full; so does an archive one of whose unpacked files failed (it is unpacked again).
    func remainingBytes(_ file: ModelFile, of component: ModelComponent) -> Int64 {
        if Self.regularFileSize(at: fileURL(file, of: component)) == file.size {
            let failed = ([file] + (file.unpack ?? [])).contains { failedHash($0, of: component) }
            return failed ? file.size : 0
        }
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

    /// Installed variants on exactly the same components as `variant`: removing it removes them too. None while
    /// another model keeps all of those files (`keepers`), since removing then deletes nothing.
    public func twins(of variant: ModelVariant, in catalog: ModelCatalog) -> [ModelVariant] {
        guard keepers(of: variant, in: catalog).isEmpty else { return [] }
        return catalog.variants.filter { other in
            other.id != variant.id && Set(other.componentIDs) == Set(variant.componentIDs) && isInstalled(other, in: catalog)
        }
    }

    /// The installed models (twins aside) that use every installed file of `variant`, so removing it would delete
    /// nothing (Z-Image Turbo while Base or Beyond Reality, on Turbo's files, is installed). Empty otherwise.
    public func keepers(of variant: ModelVariant, in catalog: ModelCatalog) -> [ModelVariant] {
        let shared = sharedComponentIDs(of: variant, in: catalog)
        let installed = catalog.components(of: variant).filter { isInstalled($0) }.map(\.id)
        guard !installed.isEmpty, installed.allSatisfy(shared.contains) else { return [] }
        let own = Set(variant.componentIDs)
        return catalog.variants.filter { other in
            other.id != variant.id && Set(other.componentIDs) != own && !own.isDisjoint(with: other.componentIDs)
                && isInstalled(other, in: catalog)
        }
    }

    /// The components other installed variants use. A twin on exactly the same components (Z-Image Turbo 4-bit and
    /// bf16) is the same download in another form: it doesn't keep them, and goes with them.
    private func sharedComponentIDs(of variant: ModelVariant, in catalog: ModelCatalog) -> Set<String> {
        let own = Set(variant.componentIDs)
        return Set(catalog.variants.filter { other in
            other.id != variant.id && Set(other.componentIDs) != own && isInstalled(other, in: catalog)
        }.flatMap(\.componentIDs))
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
