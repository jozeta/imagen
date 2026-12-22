import Foundation

/// Which entries an MLX model folder may hold. The MLX packages pick files by what a folder holds, not by imagen's list,
/// so before one loads, its folders must hold the catalog's files and imagen's own markers and nothing else
/// (`PipelineHost` for FLUX, `ZImageHost` for Z-Image).
public enum ModelFolderCheck {
    /// imagen's own files at the top of an MLX model folder (FLUX, Z-Image): the verified and failed markers (the unpack and compile
    /// entries belong to the Core ML models only).
    public static let ownNames: Set<String> = [ModelStore.markerName, ModelStore.failedName]

    /// What `unexpectedEntry` makes of one entry: allowed as it is, refused, or a listed folder to look inside.
    enum EntryVerdict { case allowed, refused, folder }

    /// Files Finder and macOS write into any folder they show or index.
    public static let macOSNames: Set<String> = [".DS_Store", ".localized", "Icon\r"]

    /// The first entry of a model folder that isn't the catalog's (a listed file or a folder on its path) or imagen's
    /// own (`ownNames`, a listed file's partial download), as a path relative to the folder; nil when none.
    /// The package picks files by what a folder holds, not by imagen's list: it merges every `flux-2-klein*` weights
    /// file, prefers a `model.safetensors` or `diffusion_pytorch_model.safetensors`, loads a `mlx-prequantized/` export
    /// in place of the weights and a `vae/` subfolder in place of the VAE. A listed file (or its partial download) must
    /// be a regular file and a folder on a listed path a real folder, never a link; an unreadable folder counts as
    /// unexpected. Files macOS writes itself (`macOSNames`, AppleDouble `._*`) are allowed as regular files at any
    /// level: the package reads files by exact name and leaves `._*` out of every weights listing.
    public static func unexpectedEntry(in directory: URL, component: ModelComponent) -> String? {
        let listed = Set(component.installedFiles.map(\.installRelativePath))
        let files = listed.union(listed.map { $0 + ModelStore.partialSuffix })
        var folders = Set<String>()
        for path in listed {
            var parts = path.split(separator: "/").dropLast()
            while !parts.isEmpty {
                folders.insert(parts.joined(separator: "/"))
                parts = parts.dropLast()
            }
        }
        func verdict(_ name: String, path: String, type: mode_t, atTop: Bool) -> EntryVerdict {
            if atTop, Self.ownNames.contains(name) { return .allowed }
            if Self.macOSNames.contains(name) || name.hasPrefix("._") || files.contains(path) {
                return type == S_IFREG ? .allowed : .refused
            }
            guard folders.contains(path), type == S_IFDIR else { return .refused }
            return .folder
        }
        func walk(_ relative: String) -> String? {
            let url = relative.isEmpty ? directory : directory.appendingPathComponent(relative)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
                return relative.isEmpty ? "." : relative
            }
            for name in names.sorted() {
                let path = relative.isEmpty ? name : relative + "/" + name
                var info = stat()
                guard lstat(directory.appendingPathComponent(path).path, &info) == 0 else { return path }
                switch verdict(name, path: path, type: info.st_mode & S_IFMT, atTop: relative.isEmpty) {
                case .allowed: continue
                case .refused: return path
                case .folder: if let found = walk(path) { return found }
                }
            }
            return nil
        }
        return walk("")
    }
}
