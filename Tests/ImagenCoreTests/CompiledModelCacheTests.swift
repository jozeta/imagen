import Foundation
import XCTest
@testable import ImagenCore

/// The compiled upscaler is cached beside its verified source and trusted only while the source is installed under
/// the same stamps, the OS build is the same and every compiled file still has its recorded stamp.
final class CompiledModelCacheTests: XCTestCase {
    var store: ModelStore!
    var fixture: ArchiveFixture!
    var scratch: URL!
    var compiles = Counter()
    var osBuild = "25A100"

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }

    override func setUpWithError() throws {
        scratch = try DownloadFixtures.temporaryRoot(self)
        fixture = try ArchiveFixture.make(in: scratch)
        store = ModelStore(root: scratch.appendingPathComponent("Models"))
        try fixture.install(in: store)
        compiles = Counter()
    }

    var folder: URL { store.directory(for: fixture.component) }
    var compiled: URL { folder.appendingPathComponent("m.mlmodelc") }
    var sidecar: URL { folder.appendingPathComponent(".imagen-compiled-m") }

    /// A stand-in for `MLModel.compileModel(at:)`: writes a small compiled folder in a temp folder of its own.
    func cache(during: ((URL) throws -> Void)? = nil) -> CompiledModelCache {
        let counter = compiles, scratch = scratch!, build = osBuild
        return CompiledModelCache(store: store, component: fixture.component, sourceFolder: fixture.top,
                                  osBuild: { build }, compile: { source in
            counter.add()
            XCTAssertEqual(source.lastPathComponent, "m.mlpackage")
            try during?(source)
            let output = scratch.appendingPathComponent("compiler-\(UUID().uuidString)/m.mlmodelc")
            try FileManager.default.createDirectory(at: output.appendingPathComponent("weights"),
                                                    withIntermediateDirectories: true)
            try Data("net \(counter.count)".utf8).write(to: output.appendingPathComponent("model.mil"))
            try DownloadFixtures.bytes(500).write(to: output.appendingPathComponent("weights/weight.bin"))
            return output
        })
    }

    func testTheFirstCallCompilesAndTheNextReuses() async throws {
        let model = try await cache().compiledModel()
        XCTAssertFalse(model.isTemporary)
        let url = model.url
        XCTAssertEqual(url.standardizedFileURL, compiled.standardizedFileURL)
        XCTAssertEqual(compiles.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sidecar.path))
        XCTAssertEqual(try String(contentsOf: url.appendingPathComponent("model.mil"), encoding: .utf8), "net 1")
        let again = try await cache().compiledModel().url
        XCTAssertEqual(again.standardizedFileURL, compiled.standardizedFileURL)
        XCTAssertEqual(compiles.count, 1)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .contains { $0.hasPrefix(".imagen-compile-") })
    }

    func assertRecompiles(_ change: () throws -> Void, line: UInt = #line) async throws {
        _ = try await cache().compiledModel()
        try change()
        _ = try await cache().compiledModel()
        XCTAssertEqual(compiles.count, 2, line: line)
        _ = try await cache().compiledModel()
        XCTAssertEqual(compiles.count, 2, "trusted again after the rebuild", line: line)
    }

    func testAChangedCompiledFileRecompiles() async throws {
        try await assertRecompiles {
            try Data("tampered".utf8).write(to: compiled.appendingPathComponent("model.mil"))
        }
    }

    func testAnExtraFileRecompiles() async throws {
        try await assertRecompiles { try Data([1]).write(to: compiled.appendingPathComponent("extra")) }
    }

    func testALinkInsideRecompiles() async throws {
        try await assertRecompiles {
            try FileManager.default.createSymbolicLink(at: compiled.appendingPathComponent("link"),
                                                       withDestinationURL: URL(fileURLWithPath: "/etc"))
        }
    }

    func testALinkInPlaceOfAFileRecompiles() async throws {
        try await assertRecompiles {
            let file = compiled.appendingPathComponent("model.mil")
            let elsewhere = scratch.appendingPathComponent("elsewhere.mil")
            try FileManager.default.moveItem(at: file, to: elsewhere)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: elsewhere)
        }
    }

    func testAnotherOSBuildRecompiles() async throws {
        try await assertRecompiles { osBuild = "25B200" }
    }

    func testAMissingSidecarRecompiles() async throws {
        try await assertRecompiles { try FileManager.default.removeItem(at: sidecar) }
    }

    func testARestampedSourceFileRecompiles() async throws {
        try await assertRecompiles {
            let manifest = folder.appendingPathComponent("\(fixture.top)/Manifest.json")
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)],
                                                  ofItemAtPath: manifest.path)
            XCTAssertEqual(store.state(of: fixture.component), .unchecked)
            try store.writeVerifiedMarker(for: fixture.component)   // as ModelCheck does after hashing it again
        }
    }

    func testASourceThatIsntInstalledIsNeverUsedOrCompiled() async throws {
        _ = try await cache().compiledModel()
        let manifest = folder.appendingPathComponent("\(fixture.top)/Manifest.json")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)],
                                              ofItemAtPath: manifest.path)
        await assertNotInstalled()
        try FileManager.default.removeItem(at: manifest)
        await assertNotInstalled()
        XCTAssertEqual(compiles.count, 1)
    }

    func assertNotInstalled(line: UInt = #line) async {
        do {
            _ = try await cache().compiledModel()
            XCTFail("expected sourceNotInstalled", line: line)
        } catch {
            XCTAssertEqual(error as? CompiledModelError, .sourceNotInstalled, line: line)
        }
    }

    func testTheOldCompiledFolderIsGoneWhileCompilingAndTheNewOneArrivesWhole() async throws {
        _ = try await cache().compiledModel()
        try Data("tampered".utf8).write(to: compiled.appendingPathComponent("model.mil"))
        let compiled = compiled, sidecar = sidecar
        _ = try await cache { _ in
            XCTAssertFalse(FileManager.default.fileExists(atPath: compiled.path), "never used half replaced")
            XCTAssertFalse(FileManager.default.fileExists(atPath: sidecar.path))
        }.compiledModel()
        XCTAssertEqual(try String(contentsOf: compiled.appendingPathComponent("model.mil"), encoding: .utf8), "net 2")
    }

    func testAReadOnlyModelsFolderCompilesToTempEachTime() async throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        addTeardownBlock { [folder] in
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
        let firstModel = try await cache().compiledModel()
        let second = try await cache().compiledModel().url
        let first = firstModel.url
        XCTAssertTrue(firstModel.isTemporary, "the caller deletes it once loaded")
        XCTAssertEqual(compiles.count, 2)
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(first.path.hasPrefix(folder.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: compiled.path))
    }

    func testACompileErrorIsPassedOn() async throws {
        struct Broken: Error {}
        do {
            _ = try await cache { _ in throw Broken() }.compiledModel()
            XCTFail("expected the compile error")
        } catch {
            XCTAssertTrue(error is Broken)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecar.path))
    }

    /// A compile that can't be stamped and cached (here a link in its output) is still used, once, uncached.
    func testACompileThatCantBeCachedIsUsedUncached() async throws {
        let model = try await cache { _ in }.compiledModel()   // first a good cache, to see it removed
        XCTAssertFalse(model.isTemporary)
        try Data("tampered".utf8).write(to: compiled.appendingPathComponent("model.mil"))
        let scratch = scratch!
        let linking = CompiledModelCache(store: store, component: fixture.component, sourceFolder: fixture.top,
                                         osBuild: { "25A100" }, compile: { _ in
            let output = scratch.appendingPathComponent("compiler-\(UUID().uuidString)/m.mlmodelc")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try Data("net".utf8).write(to: output.appendingPathComponent("model.mil"))
            try FileManager.default.createSymbolicLink(at: output.appendingPathComponent("link"),
                                                       withDestinationURL: URL(fileURLWithPath: "/etc"))
            return output
        })
        let uncached = try await linking.compiledModel()
        XCTAssertTrue(uncached.isTemporary)
        XCTAssertTrue(uncached.url.path.hasPrefix(scratch.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: uncached.url.appendingPathComponent("model.mil").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: compiled.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecar.path))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .contains { $0.hasPrefix(".imagen-compile-") })
    }

    func testTheOSBuildIsReadFromTheSystem() {
        XCTAssertFalse(CompiledModelCache.currentOSBuild().isEmpty)
    }
}
