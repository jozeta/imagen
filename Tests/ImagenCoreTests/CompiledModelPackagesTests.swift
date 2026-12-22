import Foundation
import XCTest
@testable import ImagenCore

/// A component with several Core ML packages (SAM's three) keeps one compiled model and one sidecar per package; an
/// older version's single `.imagen-compiled` sidecar is removed.
final class CompiledModelPackagesTests: XCTestCase {
    var store: ModelStore!
    var component: ModelComponent!
    var scratch: URL!
    var compiles: [String: Int] = [:]
    let lock = NSLock()

    override func setUpWithError() throws {
        scratch = try DownloadFixtures.temporaryRoot(self)
        store = ModelStore(root: scratch.appendingPathComponent("Models"))
        let contents = [Data("a manifest".utf8), DownloadFixtures.bytes(300, seed: 1),
                        Data("b manifest".utf8), DownloadFixtures.bytes(200, seed: 2)]
        let files = zip(["A.mlpackage/Manifest.json", "A.mlpackage/Data/weight.bin",
                         "B.mlpackage/Manifest.json", "B.mlpackage/Data/weight.bin"], contents).map {
            DownloadFixtures.file($0.0, content: $0.1)
        }
        component = ModelComponent(id: "seg", role: .segmenter, repo: "org/seg", revision: DownloadFixtures.rev40,
                                   installPath: "segmenters/seg", files: files)
        try DownloadFixtures.install(component, contents: contents, in: store)
    }

    var folder: URL { store.directory(for: component) }

    func count(_ name: String) -> Int { lock.withLock { compiles[name] ?? 0 } }

    func cache(_ package: String) -> CompiledModelCache {
        let scratch = scratch!
        return CompiledModelCache(store: store, component: component, sourceFolder: package,
                                  osBuild: { "25A100" }, compile: { [self] source in
            let name = (source.lastPathComponent as NSString).deletingPathExtension
            lock.withLock { compiles[name, default: 0] += 1 }
            let output = scratch.appendingPathComponent("compiler-\(UUID().uuidString)/\(name).mlmodelc")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try Data("net \(name)".utf8).write(to: output.appendingPathComponent("model.mil"))
            return output
        })
    }

    func testEachPackageKeepsItsOwnCompiledModelAndSidecar() async throws {
        let first = try await cache("A.mlpackage").compiledModel()
        let second = try await cache("B.mlpackage").compiledModel()
        XCTAssertEqual(first.url.lastPathComponent, "A.mlmodelc")
        XCTAssertEqual(second.url.lastPathComponent, "B.mlmodelc")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".imagen-compiled-A").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".imagen-compiled-B").path))
        _ = try await cache("A.mlpackage").compiledModel()
        _ = try await cache("B.mlpackage").compiledModel()
        XCTAssertEqual(count("A"), 1, "reused")
        XCTAssertEqual(count("B"), 1, "reused")
    }

    func testAChangedCompiledFileOfOnePackageRecompilesThatOneOnly() async throws {
        _ = try await cache("A.mlpackage").compiledModel()
        _ = try await cache("B.mlpackage").compiledModel()
        try Data("tampered".utf8).write(to: folder.appendingPathComponent("A.mlmodelc/model.mil"))
        _ = try await cache("A.mlpackage").compiledModel()
        _ = try await cache("B.mlpackage").compiledModel()
        XCTAssertEqual(count("A"), 2)
        XCTAssertEqual(count("B"), 1)
    }

    func testALegacySidecarIsRemovedAndThePackageCompilesOnce() async throws {
        let legacy = folder.appendingPathComponent(".imagen-compiled")
        try Data("{}".utf8).write(to: legacy)
        _ = try await cache("A.mlpackage").compiledModel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        _ = try await cache("A.mlpackage").compiledModel()
        XCTAssertEqual(count("A"), 1)
    }

    /// An older version's cache: `A.mlmodelc` with the single sidecar. The sidecar goes, and the package is compiled
    /// again under its own sidecar (the app is unreleased: one recompile, seconds).
    func testAnOlderVersionsCacheIsCompiledAgainOnce() async throws {
        _ = try await cache("A.mlpackage").compiledModel()
        try FileManager.default.moveItem(at: folder.appendingPathComponent(".imagen-compiled-A"),
                                         to: folder.appendingPathComponent(".imagen-compiled"))
        _ = try await cache("A.mlpackage").compiledModel()
        _ = try await cache("A.mlpackage").compiledModel()
        XCTAssertEqual(count("A"), 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".imagen-compiled").path))
        XCTAssertEqual(CompiledModelCache.sidecarPrefix, ".imagen-compiled-")
        XCTAssertEqual(CompiledModelCache.legacySidecarName, ".imagen-compiled")
    }
}
