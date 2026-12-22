import XCTest
@testable import ImagenCore

/// Two models on exactly the same files (Z-Image Turbo 4-bit and bf16) are one download: removing either frees the
/// files and removes both. A model that adds files of its own (Z-Image Base) still keeps the shared ones.
final class ModelStoreTwinTests: XCTestCase {
    private func installed() throws -> (store: ModelStore, catalog: ModelCatalog) {
        let models = try ZImageTestCatalog.make(self)
        for component in models.catalog.components {
            let folder = models.store.directory(for: component)
            for file in component.files {
                let url = folder.appendingPathComponent(file.installRelativePath)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("abc".utf8).write(to: url)
            }
            try models.store.writeVerifiedMarker(for: component)
        }
        return models
    }

    func testRemovingATwinFreesTheFilesAndBothTwins() throws {
        let (store, catalog) = try installed()
        let fourBit = try XCTUnwrap(catalog.variant(id: "four-bit")), bf16 = try XCTUnwrap(catalog.variant(id: "bf16"))
        let withoutBase = try ModelCatalog(components: catalog.components, variants: [fourBit, bf16])
        XCTAssertEqual(store.freedSize(bf16, in: withoutBase), 3)
        try store.delete(bf16, in: withoutBase)
        XCTAssertFalse(store.isInstalled(fourBit, in: withoutBase))
        XCTAssertFalse(store.isInstalled(bf16, in: withoutBase))
    }

    @MainActor
    func testTheQuestionNamesTheTwinThatGoesToo() throws {
        let (store, catalog) = try installed()
        let bf16 = try XCTUnwrap(catalog.variant(id: "bf16"))
        let fourBit = try XCTUnwrap(catalog.variant(id: "four-bit"))
        let withoutBase = try ModelCatalog(components: catalog.components, variants: [fourBit, bf16])
        XCTAssertEqual(store.twins(of: bf16, in: withoutBase).map(\.id), ["four-bit"])
        XCTAssertEqual(store.twins(of: try XCTUnwrap(catalog.variant(id: "base")), in: catalog), [])
        XCTAssertEqual(StudioState.removeQuestion("Z-Image Turbo (bf16)", freedBytes: 20_500_000_000,
                                                  alsoRemoves: ["Z-Image Turbo (4-bit)"]),
                       "Remove Z-Image Turbo (bf16)? This frees 20.5 GB and also removes Z-Image Turbo (4-bit), which "
                           + "uses the same files. Features that need it are turned off until you download it again.")
    }

    /// While Base keeps the shared files, removing either Turbo would delete nothing: the row says what uses them and
    /// offers no Remove, and no twin is said to go.
    func testATwinWhoseFilesAnotherModelKeepsIsUsedByIt() throws {
        let (store, catalog) = try installed()
        let fourBit = try XCTUnwrap(catalog.variant(id: "four-bit")), bf16 = try XCTUnwrap(catalog.variant(id: "bf16"))
        XCTAssertEqual(store.twins(of: bf16, in: catalog), [], "nothing goes")
        XCTAssertEqual(store.keepers(of: fourBit, in: catalog).map(\.id), ["base"])
        XCTAssertEqual(store.keepers(of: try XCTUnwrap(catalog.variant(id: "base")), in: catalog), [])
        let rows = ModelTable.rows(catalog: catalog, store: store, physicalMemory: 64 << 30, tier: .xlarge,
                                   downloads: [:], adultContent: true)
        XCTAssertEqual(rows.first { $0.id == "four-bit" }?.action, .usedBy(["base"]))
        XCTAssertEqual(rows.first { $0.id == "base" }?.action, .remove(freedBytes: 3))
        XCTAssertEqual(ModelRow.usedByText(["Beyond Reality (Z-Image)"]),
                       "Used by Beyond Reality (Z-Image): remove that first.")
        XCTAssertEqual(ModelRow.usedByText(["A", "B"]), "Used by A and B: remove those first.")
    }

    func testAModelWithFilesOfItsOwnKeepsTheSharedOnes() throws {
        let (store, catalog) = try installed()
        let fourBit = try XCTUnwrap(catalog.variant(id: "four-bit")), base = try XCTUnwrap(catalog.variant(id: "base"))
        XCTAssertEqual(store.freedSize(fourBit, in: catalog), 0, "Base still needs the shared files")
        try store.delete(fourBit, in: catalog)
        XCTAssertTrue(store.isInstalled(base, in: catalog))
        XCTAssertEqual(store.freedSize(base, in: catalog), 3, "only its own transformer")
    }
}

/// A shared snapshot with two twins on it (four-bit, bf16) and Base on it plus its own transformer; 3-byte files.
enum ZImageTestCatalog {
    static func make(_ test: XCTestCase) throws -> (store: ModelStore, catalog: ModelCatalog) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-twins-\(UUID().uuidString)")
        test.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let component = { (id: String, path: String) in
            ModelComponent(id: id, role: .transformer, repo: "test/\(id)", revision: String(repeating: "b", count: 40),
                           installPath: "test/\(id)",
                           files: [ModelFile(path: path, size: 3, sha256: String(repeating: "a", count: 64), installName: nil)])
        }
        let shared = component("shared", "transformer/model.safetensors")
        let own = component("own", "transformer/model.safetensors")
        let licence = try XCTUnwrap(URL(string: "https://example.invalid/licence"))
        let variant = { (id: String, quantization: Quantization, components: [String]) in
            ModelVariant(id: id, displayName: id, quantization: quantization, licence: "Apache-2.0", licenceURL: licence,
                         componentIDs: components, peaks: [PeakMemory(kind: .create, side: 1024, bytes: 1)],
                         defaultSteps: 8, tasks: [.create], engine: .zImage, adult: true)
        }
        let catalog = try ModelCatalog(components: [shared, own], variants: [
            variant("four-bit", .q4, ["shared"]), variant("bf16", .bf16, ["shared"]),
            variant("base", .q8, ["shared", "own"]),
        ])
        return (ModelStore(root: root), catalog)
    }
}
