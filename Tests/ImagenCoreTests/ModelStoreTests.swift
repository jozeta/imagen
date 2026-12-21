import XCTest
@testable import ImagenCore

final class ModelStoreTests: XCTestCase {
    typealias Fixture = DownloadFixtures

    let weights = Fixture.bytes(40)
    let config = Fixture.bytes(12, seed: 3)

    var transformer: ModelComponent {
        Fixture.component("transformer", installPath: "org/model-bf16", files: [
            Fixture.file("transformer/w.safetensors", content: weights),
            Fixture.file("vae/config.json", content: config, installName: "config.json"),
        ])
    }

    func testDefaultRootIsInApplicationSupport() {
        XCTAssertTrue(ModelStore.defaultRoot.path.hasSuffix("/Library/Application Support/imagen/Models"))
    }

    func testDirectoryIsRootPlusInstallPath() throws {
        let root = try Fixture.temporaryRoot(self)
        let store = ModelStore(root: root)
        XCTAssertEqual(store.directory(for: transformer).standardizedFileURL.path,
                       root.appendingPathComponent("org/model-bf16").standardizedFileURL.path)
    }

    func testContainmentCheckRejectsPathsOutsideTheRoot() throws {
        let root = try Fixture.temporaryRoot(self)
        XCTAssertTrue(ModelStore.isContained(root.appendingPathComponent("org/model"), in: root))
        XCTAssertFalse(ModelStore.isContained(root.appendingPathComponent("../elsewhere"), in: root))
        XCTAssertFalse(ModelStore.isContained(root.appendingPathComponent("org/../../elsewhere"), in: root))
        XCTAssertFalse(ModelStore.isContained(root, in: root), "a component never installs into the root itself")
        XCTAssertFalse(ModelStore.isContained(URL(fileURLWithPath: root.path + "-sibling/x"), in: root))
    }

    func testContainmentDoesNotDependOnWhatExists() throws {
        // Foundation's standardizing drops a leading /private only from paths that exist, so an existing root under
        // /private compared with a component folder not made yet must still count as inside.
        let temporary = try Fixture.temporaryRoot(self).resolvingSymlinksInPath()
        let root = URL(fileURLWithPath: temporary.path.hasPrefix("/private") ? temporary.path : "/private" + temporary.path,
                       isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
        XCTAssertTrue(ModelStore.isContained(root.appendingPathComponent("not-made-yet/model"), in: root))
        XCTAssertFalse(ModelStore.isContained(root.appendingPathComponent("not-made-yet/../../elsewhere"), in: root))
        XCTAssertFalse(ModelStore(root: root).isInstalled(transformer), "no crash on a folder not made yet")
    }

    func testInstalledComponentNeedsMarkerAndEveryFileAtItsSize() throws {
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        XCTAssertFalse(store.isInstalled(transformer))
        try Fixture.install(transformer, contents: [weights, config], in: store)
        XCTAssertTrue(store.isInstalled(transformer))
        let installed = store.directory(for: transformer).appendingPathComponent("config.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.path), "installName decides the file's place")
    }

    func testMarkerWithAnotherRevisionIsNotInstalled() throws {
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        try Fixture.install(transformer, contents: [weights, config], in: store, marker: String(repeating: "f", count: 40))
        XCTAssertFalse(store.isInstalled(transformer))
    }

    func testFileOfWrongSizeIsNotInstalled() throws {
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        try Fixture.install(transformer, contents: [weights.prefix(39), config], in: store)
        XCTAssertFalse(store.isInstalled(transformer))
    }

    func testPartialDownloadIsNotInstalled() throws {
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        let dir = store.directory(for: transformer)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("transformer"),
                                                withIntermediateDirectories: true)
        try weights.write(to: dir.appendingPathComponent("transformer/w.safetensors.partial"))
        try config.write(to: dir.appendingPathComponent("config.json"))
        XCTAssertFalse(store.isInstalled(transformer))
        // Every file in place but no marker: still not installed.
        try weights.write(to: dir.appendingPathComponent("transformer/w.safetensors"))
        XCTAssertFalse(store.isInstalled(transformer))
    }

    // q4 and bf16 share the transformer and the VAE; each has its own text encoder.
    func sharedCatalog() throws -> (ModelCatalog, [String: ModelComponent]) {
        let parts = [
            Fixture.component("transformer-bf16", installPath: "org/klein-bf16", files: [Fixture.file("w.safetensors", content: weights)]),
            Fixture.component("vae", installPath: "org/klein-vae", files: [Fixture.file("vae/config.json", content: config,
                                                                             installName: "config.json")]),
            Fixture.component("te-4bit", installPath: "text-encoders/4bit", files: [Fixture.file("m.safetensors", content: config)]),
            Fixture.component("te-8bit", installPath: "text-encoders/8bit", files: [Fixture.file("m.safetensors", content: weights)]),
        ]
        let catalog = try ModelCatalog(components: parts, variants: [
            Fixture.variant("q4", components: ["transformer-bf16", "vae", "te-4bit"]),
            Fixture.variant("bf16", components: ["transformer-bf16", "vae", "te-8bit"]),
        ])
        return (catalog, Dictionary(uniqueKeysWithValues: parts.map { ($0.id, $0) }))
    }

    func testVariantIsInstalledWhenAllItsComponentsAre() throws {
        let (catalog, parts) = try sharedCatalog()
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        let q4Variant = try XCTUnwrap(catalog.variant(id: "q4"))
        try Fixture.install(parts["transformer-bf16"]!, contents: [weights], in: store)
        try Fixture.install(parts["vae"]!, contents: [config], in: store)
        XCTAssertFalse(store.isInstalled(q4Variant, in: catalog))
        XCTAssertEqual(store.installedSize(q4Variant, in: catalog), Int64(weights.count + config.count))
        try Fixture.install(parts["te-4bit"]!, contents: [config], in: store)
        XCTAssertTrue(store.isInstalled(q4Variant, in: catalog))
        XCTAssertEqual(store.installedSize(q4Variant, in: catalog), Int64(weights.count + 2 * config.count))
    }

    func testBytesToDownloadSkipsInstalledPartsAndPartialBytes() throws {
        let (catalog, parts) = try sharedCatalog()
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        let q4Variant = try XCTUnwrap(catalog.variant(id: "q4"))
        XCTAssertEqual(store.bytesToDownload(q4Variant, in: catalog), catalog.downloadSize(of: q4Variant))

        // The shared transformer is installed; 5 bytes of the text encoder are already in its partial file.
        try Fixture.install(parts["transformer-bf16"]!, contents: [weights], in: store)
        let encoder = store.directory(for: parts["te-4bit"]!)
        try FileManager.default.createDirectory(at: encoder, withIntermediateDirectories: true)
        try config.prefix(5).write(to: encoder.appendingPathComponent("m.safetensors.partial"))
        XCTAssertEqual(store.bytesToDownload(q4Variant, in: catalog), Int64(config.count + config.count - 5))

        // A partial larger than the file is started again, so it counts in full.
        try (config + config).write(to: encoder.appendingPathComponent("m.safetensors.partial"))
        XCTAssertEqual(store.bytesToDownload(q4Variant, in: catalog), Int64(2 * config.count))

        try Fixture.install(parts["vae"]!, contents: [config], in: store)
        try Fixture.install(parts["te-4bit"]!, contents: [config], in: store)
        XCTAssertEqual(store.bytesToDownload(q4Variant, in: catalog), 0)
    }

    func testDeleteKeepsSharedComponents() throws {
        let (catalog, parts) = try sharedCatalog()
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        let q4Variant = try XCTUnwrap(catalog.variant(id: "q4"))
        let bf16 = try XCTUnwrap(catalog.variant(id: "bf16"))
        try Fixture.install(parts["transformer-bf16"]!, contents: [weights], in: store)
        try Fixture.install(parts["vae"]!, contents: [config], in: store)
        try Fixture.install(parts["te-4bit"]!, contents: [config], in: store)
        try Fixture.install(parts["te-8bit"]!, contents: [weights], in: store)

        try store.delete(q4Variant, in: catalog)

        XCTAssertFalse(store.isInstalled(q4Variant, in: catalog))
        XCTAssertTrue(store.isInstalled(bf16, in: catalog))
        XCTAssertTrue(store.isInstalled(parts["transformer-bf16"]!))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory(for: parts["te-4bit"]!).path))

        try store.delete(bf16, in: catalog)
        for part in parts.values {
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory(for: part).path), part.id)
        }
    }

    func testFreedSizeCountsOnlyPartsNoOtherInstalledModelUses() throws {
        let (catalog, parts) = try sharedCatalog()
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        let q4Variant = try XCTUnwrap(catalog.variant(id: "q4"))
        let bf16 = try XCTUnwrap(catalog.variant(id: "bf16"))
        try Fixture.install(parts["transformer-bf16"]!, contents: [weights], in: store)
        try Fixture.install(parts["vae"]!, contents: [config], in: store)
        try Fixture.install(parts["te-4bit"]!, contents: [config], in: store)
        let size = { (ids: [String]) in ids.flatMap { parts[$0]!.files }.reduce(Int64(0)) { $0 + $1.size } }

        // Only q4 is installed: deleting it frees all of it.
        XCTAssertEqual(store.freedSize(q4Variant, in: catalog), store.installedSize(q4Variant, in: catalog))
        try Fixture.install(parts["te-8bit"]!, contents: [weights], in: store)
        // bf16 now shares the transformer and VAE: deleting q4 frees only its own text encoder.
        XCTAssertEqual(store.freedSize(q4Variant, in: catalog), size(["te-4bit"]))
        XCTAssertEqual(store.freedSize(bf16, in: catalog), size(["te-8bit"]))
    }

    func testDeleteRemovesPartialFilesOfItsOwnComponents() throws {
        let (catalog, parts) = try sharedCatalog()
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        let q4Variant = try XCTUnwrap(catalog.variant(id: "q4"))
        let dir = store.directory(for: parts["te-4bit"]!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try config.prefix(3).write(to: dir.appendingPathComponent("m.safetensors.partial"))
        try store.delete(q4Variant, in: catalog)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }
}
