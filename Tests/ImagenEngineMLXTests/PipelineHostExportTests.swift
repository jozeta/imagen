import Foundation
@testable import ImagenCore
import XCTest
@testable import ImagenEngineMLX

/// Only files imagen installed and checked reach the package: it loads every `.safetensors` in a model folder (merged
/// into the checked weights) and a `mlx-prequantized/` export in place of them, so a model folder holding anything
/// the catalog doesn't list is refused before the package is touched.
final class PipelineHostExportTests: XCTestCase {
    private enum Kind: CaseIterable { case folder, file, link }

    private func plant(_ name: String, _ kind: Kind, in models: EngineTestModels, role: ComponentRole) throws {
        let component = try XCTUnwrap(models.catalog.components(of: models.variant).first { $0.role == role })
        let url = models.store.directory(for: component).appendingPathComponent(name)
        switch kind {
        case .folder: try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        case .file: try Data("x".utf8).write(to: url)
        case .link: try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: "/nonexistent")
        }
    }

    private func assertRefused(_ models: EngineTestModels, entry: String, _ label: String,
                               line: UInt = #line) async {
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        do {
            _ = try await host.run(models.request(.text), progress: { _ in })
            XCTFail("expected a refusal (\(label))", line: line)
        } catch let error as MLXEngineError {
            XCTAssertEqual(error, .unexpectedFile(variantID: models.variant.id, name: entry), label, line: line)
        } catch {
            XCTFail("unexpected \(error) (\(label))", line: line)
        }
        XCTAssertEqual(factory.made, [], label, line: line)
    }

    func testAPrequantizedExportBesideTheWeightsIsRefused() async throws {
        for kind in Kind.allCases {
            let models = try EngineTestModels(self)
            try plant("mlx-prequantized", kind, in: models, role: .transformer)
            await assertRefused(models, entry: "mlx-prequantized", "\(kind)")
        }
    }

    /// A stray weights file the package would merge in, beside the transformer or the text encoder.
    func testAnUnlistedWeightsFileIsRefused() async throws {
        for (name, role) in [("model.safetensors", ComponentRole.transformer),
                             ("flux-2-klein-x.safetensors", .transformer), ("extra.safetensors", .textEncoder)] {
            let models = try EngineTestModels(self)
            try plant(name, .file, in: models, role: role)
            await assertRefused(models, entry: name, name)
        }
    }

    /// Only imagen's exact marker names are its own: any other `.imagen-` name, a weights file or a link, counts.
    func testAnotherImagenPrefixedNameIsRefused() async throws {
        for kind in [Kind.file, .link] {
            let models = try EngineTestModels(self)
            let name = ".imagen-x-00001-of-00001.safetensors"
            try plant(name, kind, in: models, role: .textEncoder)
            await assertRefused(models, entry: name, "\(kind)")
        }
    }

    /// Files macOS writes itself (Finder's `.DS_Store`, AppleDouble `._*` on other disks) don't block a model.
    func testFilesMacOSWritesAreAllowed() async throws {
        let models = try EngineTestModels(self)
        try plant(".DS_Store", .file, in: models, role: .transformer)
        try plant("._weights.bin", .file, in: models, role: .textEncoder)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        _ = try await host.run(models.request(.text), progress: { _ in })
        XCTAssertEqual(factory.made.count, 1)
    }

    /// ... but only as plain files: a `._` folder or link counts.
    func testAMacOSNameThatIsntAFileIsRefused() async throws {
        for (name, kind) in [("._x", Kind.folder), (".DS_Store", .link)] {
            let models = try EngineTestModels(self)
            try plant(name, kind, in: models, role: .transformer)
            await assertRefused(models, entry: name, name)
        }
    }

    /// A listed file that is a link (to a checked copy elsewhere, or not) counts: the package would follow it.
    func testAListedFileThatIsALinkIsRefused() async throws {
        let models = try EngineTestModels(self)
        let component = try XCTUnwrap(models.catalog.components(of: models.variant).first { $0.role == .transformer })
        let folder = models.store.directory(for: component)
        let elsewhere = folder.deletingLastPathComponent().appendingPathComponent("elsewhere.bin")
        try FileManager.default.moveItem(at: folder.appendingPathComponent("weights.bin"), to: elsewhere)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("weights.bin"),
                                                   withDestinationURL: elsewhere)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        do {
            _ = try await host.run(models.request(.text), progress: { _ in })
            XCTFail("expected a refusal")
        } catch let error as MLXEngineError {
            XCTAssertTrue([.unexpectedFile(variantID: models.variant.id, name: "weights.bin"),
                           .modelsMissing(variantID: models.variant.id)].contains(error), "\(error)")
        }
        XCTAssertEqual(factory.made, [])
    }

    /// Anything nested inside an unlisted folder is reported by the folder.
    func testANestedUnlistedFileIsReportedByItsFolder() async throws {
        let models = try EngineTestModels(self)
        try plant("sub/inner.safetensors", .folder, in: models, role: .transformer)
        await assertRefused(models, entry: "sub", "nested")
    }

    /// imagen's own files (the verified marker, which the fixture writes, and a partial download of a listed file)
    /// don't count.
    func testImagensOwnFilesAreAllowed() async throws {
        let models = try EngineTestModels(self)
        try plant("weights.bin" + ModelStore.partialSuffix, .file, in: models, role: .transformer)
        let factory = FakeFactory()
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        _ = try await host.run(models.request(.text), progress: { _ in })
        XCTAssertEqual(factory.made.count, 1)
    }

    /// A file that appears while a run waits for the one in progress is still caught: the folders are checked once the
    /// run holds the gate, right before the package may load anything.
    func testAFilePlantedWhileARunWaitsIsRefused() async throws {
        let models = try EngineTestModels(self)
        let factory = FakeFactory(loadingOpen: false)
        let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
        let first = Task { try await host.run(models.request(.text), progress: { _ in }) }
        try await factory.waitUntilGenerating()
        let second = Task { try await host.run(models.request(.text, width: 64, height: 32), progress: { _ in }) }
        while await host.waitingCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
        try plant("model.safetensors", .file, in: models, role: .transformer)
        factory.loading.open()
        _ = try await first.value
        do {
            _ = try await second.value
            XCTFail("expected a refusal")
        } catch let error as MLXEngineError {
            XCTAssertEqual(error, .unexpectedFile(variantID: models.variant.id, name: "model.safetensors"))
        }
    }
}
