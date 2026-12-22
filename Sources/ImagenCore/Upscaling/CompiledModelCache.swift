import CryptoKit
import Darwin
import Foundation

/// A compiled model's folder, and whether it is a one-time compile the caller deletes once the model is loaded.
public struct CompiledModel: Equatable, Sendable {
    public let url: URL
    public let isTemporary: Bool
}

public enum CompiledModelError: Error, Equatable, Sendable {
    /// The model's component isn't installed under verified stamps, so its source can't be compiled or trusted.
    case sourceNotInstalled
}

/// The compiled form of a verified model package (Core ML's `.mlmodelc`), kept beside it in the models folder so the
/// system finds it at the same path next time (loading at a new path rebuilds the Neural Engine plan, seconds).
///
/// `<component>/<name>.mlmodelc` is trusted only when the component is `.installed`, and its sidecar
/// `.imagen-compiled-<name>` (one per package: SAM's component holds three) records the same revision and source stamps
/// as now, the same OS build, and exactly the compiled files there are, each a regular file with its recorded stamp.
/// Otherwise it is removed and compiled again from the verified package, copied into a temporary folder beside it,
/// stamped, and renamed into place. A models folder that can't be written gets the compiler's own output, compiled
/// again each time. An earlier version's single `.imagen-compiled` sidecar is
/// deleted when found, so its package compiles once more under its own sidecar.
public struct CompiledModelCache: Sendable {
    public typealias Compile = @Sendable (URL) async throws -> URL

    static let sidecarPrefix = ".imagen-compiled-"
    /// The one sidecar per component an earlier version kept.
    static let legacySidecarName = ".imagen-compiled"
    static let tempPrefix = ".imagen-compile-"

    private let store: ModelStore
    private let component: ModelComponent
    private let sourceFolder: String
    private let osBuild: @Sendable () -> String
    private let compile: Compile

    /// `sourceFolder` is the package's folder name in the component (`RealESRGAN-x4plus.mlpackage`).
    public init(store: ModelStore, component: ModelComponent, sourceFolder: String,
                osBuild: @escaping @Sendable () -> String = { CompiledModelCache.currentOSBuild() },
                compile: @escaping Compile) {
        self.store = store
        self.component = component
        self.sourceFolder = sourceFolder
        self.osBuild = osBuild
        self.compile = compile
    }

    /// The macOS build (`kern.osversion`, e.g. "25A354").
    public static func currentOSBuild() -> String {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &bytes, &size, nil, 0) == 0 else { return "" }
        return String(cString: bytes)
    }

    private struct Sidecar: Codable, Equatable {
        var revision: String
        var source: [String: ModelStore.Stamp]
        var osBuild: String
        var compiled: [String: CompiledFile]
    }

    private struct CompiledFile: Codable, Equatable {
        var stamp: ModelStore.Stamp
        var sha256: String
    }

    private var folder: URL { store.directory(for: component) }
    private var compiledURL: URL {
        folder.appendingPathComponent((sourceFolder as NSString).deletingPathExtension + ".mlmodelc", isDirectory: true)
    }
    private var sidecarURL: URL {
        folder.appendingPathComponent(Self.sidecarPrefix + (sourceFolder as NSString).deletingPathExtension)
    }

    /// The compiled model's folder: the cached one when it can be trusted, else a fresh compile, cached when the models
    /// folder can take it. An uncached compile (`isTemporary`) is the compiler's own output: the caller deletes it once
    /// the model is loaded.
    public func compiledModel() async throws -> CompiledModel {
        guard store.state(of: component) == .installed, let source = sourceStamps(), !source.isEmpty else {
            throw CompiledModelError.sourceNotInstalled
        }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(Self.legacySidecarName))
        let expected = Sidecar(revision: component.revision, source: source, osBuild: osBuild(), compiled: [:])
        if let cached = trustedCache(expected) { return CompiledModel(url: cached, isTemporary: false) }

        let fileManager = FileManager.default
        try? fileManager.removeItem(at: sidecarURL)
        try? fileManager.removeItem(at: compiledURL)
        removeStaleTempFolders()
        let output = try await compile(folder.appendingPathComponent(sourceFolder, isDirectory: true))
        guard store(output, expected: expected) else {
            // The models folder can't be written, or the copy couldn't be stamped: this time only, uncached.
            try? fileManager.removeItem(at: sidecarURL)
            try? fileManager.removeItem(at: compiledURL)
            return CompiledModel(url: output, isTemporary: true)
        }
        try? fileManager.removeItem(at: output)   // the compiler's own copy, in the system's temp folder
        return CompiledModel(url: compiledURL, isTemporary: false)
    }

    /// Copies `output` into a temporary folder beside the cache, stamps it and renames it into place, then writes the
    /// sidecar; false if any step fails.
    private func store(_ output: URL, expected: Sidecar) -> Bool {
        let fileManager = FileManager.default
        let temp = folder.appendingPathComponent(Self.tempPrefix + UUID().uuidString, isDirectory: true)
        guard (try? fileManager.createDirectory(at: temp, withIntermediateDirectories: false)) != nil else { return false }
        defer { try? fileManager.removeItem(at: temp) }
        let staged = temp.appendingPathComponent(compiledURL.lastPathComponent, isDirectory: true)
        guard (try? fileManager.copyItem(at: output, to: staged)) != nil,
              let files = (try? Self.files(in: staged, hashing: true)) ?? nil,
              rename(staged.path, compiledURL.path) == 0 else { return false }
        var sidecar = expected
        sidecar.compiled = files
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(sidecar), (try? data.write(to: sidecarURL, options: .atomic)) != nil else {
            return false
        }
        return true
    }

    /// The installed stamps of the package's files (the source of the compile).
    private func sourceStamps() -> [String: ModelStore.Stamp]? {
        store.currentStamps(of: component)?.filter { $0.key.hasPrefix(sourceFolder + "/") }
    }

    private func trustedCache(_ expected: Sidecar) -> URL? {
        guard let data = try? Data(contentsOf: sidecarURL),
              let sidecar = try? JSONDecoder().decode(Sidecar.self, from: data),
              sidecar.revision == expected.revision, sidecar.source == expected.source,
              sidecar.osBuild == expected.osBuild, !sidecar.compiled.isEmpty,
              let files = try? Self.files(in: compiledURL, hashing: false),
              files.mapValues(\.stamp) == sidecar.compiled.mapValues(\.stamp) else { return nil }
        return compiledURL
    }

    private func removeStaleTempFolders() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(Self.tempPrefix) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Every file under `root` by relative path, walked with `lstat`; nil when `root` isn't a folder or anything in it
    /// is a link or not a regular file or folder. `hashing` adds each file's SHA-256 (empty otherwise).
    private static func files(in root: URL, hashing: Bool) throws -> [String: CompiledFile]? {
        guard kind(of: root) == S_IFDIR else { return nil }
        var result: [String: CompiledFile] = [:]
        var pending = [""]
        while let relative = pending.popLast() {
            let url = relative.isEmpty ? root : root.appendingPathComponent(relative)
            for name in try FileManager.default.contentsOfDirectory(atPath: url.path) {
                let path = relative.isEmpty ? name : "\(relative)/\(name)"
                let item = root.appendingPathComponent(path)
                switch kind(of: item) {
                case S_IFDIR:
                    pending.append(path)
                case S_IFREG:
                    guard let stamp = ModelStore.stamp(at: item) else { return nil }
                    result[path] = CompiledFile(stamp: stamp, sha256: hashing ? try ModelCheck.sha256(ofFileAt: item) : "")
                default:
                    return nil
                }
            }
        }
        return result
    }

    private static func kind(of url: URL) -> mode_t? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info.st_mode & S_IFMT : nil
    }
}
