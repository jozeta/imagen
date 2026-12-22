import XCTest
@testable import ImagenCore

final class ModelCatalogTests: XCTestCase {
    static let rev = String(repeating: "a", count: 40)
    static let sha = String(repeating: "b", count: 64)

    func file(_ path: String, size: Int64 = 10, sha: String = sha, installName: String? = nil) -> [String: Any] {
        var json: [String: Any] = ["path": path, "size": size, "sha256": sha]
        if let installName { json["installName"] = installName }
        return json
    }

    func component(_ id: String, revision: String = rev, installPath: String? = nil, repo: String = "org/repo",
                   files: [[String: Any]]? = nil) -> [String: Any] {
        ["id": id, "role": "transformer", "repo": repo, "revision": revision, "installPath": installPath ?? "models/\(id)",
         "files": files ?? [file("w.safetensors")]]
    }

    func variant(_ id: String, components: [String], steps: Int = 4, tasks: [String] = ["create", "replace", "remove", "instruct"])
        -> [String: Any] {
        ["id": id, "displayName": id, "quantization": "q4", "licence": "Apache-2.0",
         "licenceURL": "https://example.com/LICENSE", "componentIDs": components,
         "peaks": [["kind": "create", "side": 512, "bytes": 1000]], "defaultSteps": steps, "tasks": tasks]
    }

    func decode(components: [[String: Any]], variants: [[String: Any]]) throws -> ModelCatalog {
        let data = try JSONSerialization.data(withJSONObject: ["components": components, "variants": variants])
        return try ModelCatalog.decode(data)
    }

    func assertRejects(_ expected: CatalogError, components: [[String: Any]], variants: [[String: Any]]? = nil,
                       line: UInt = #line) {
        let variants = variants ?? [variant("v", components: components.compactMap { $0["id"] as? String })]
        XCTAssertThrowsError(try decode(components: components, variants: variants), line: line) {
            XCTAssertEqual($0 as? CatalogError, expected, line: line)
        }
    }

    func testBundledCatalogIsValid() {
        let catalog = ModelCatalog.bundled
        XCTAssertFalse(catalog.variants.isEmpty)
        for variant in catalog.variants { XCTAssertFalse(catalog.components(of: variant).isEmpty) }
        XCTAssertEqual(catalog.downloadSize(of: catalog.variant(id: "flux2-klein-4b-q4")!), 10_196_526_161)   // spike total
    }

    func testBundledDownloadTotalsMatchTheSpike() throws {
        let catalog = ModelCatalog.bundled
        XCTAssertEqual(catalog.downloadSize(of: try XCTUnwrap(catalog.variant(id: "flux2-klein-4b-q8"))), 8_334_214_451)
        XCTAssertEqual(catalog.downloadSize(of: try XCTUnwrap(catalog.variant(id: "flux2-klein-4b-bf16"))), 12_207_662_733)
        let fourB = catalog.variants.filter { $0.engine == .flux2 && $0.family == .klein4B }.flatMap(catalog.components(of:))
        let all = Dictionary(fourB.map { ($0.id, $0) }) { first, _ in first }.values.flatMap(\.files)
            .reduce(Int64(0)) { $0 + $1.size }
        XCTAssertEqual(all, 18_362_618_913)
        XCTAssertEqual(catalog.downloadSize(of: try XCTUnwrap(catalog.variant(id: "realesrgan-x4plus"))), 30_996_079)
    }

    func testBundledVariantsAreKleinWithEveryTask() {
        let catalog = ModelCatalog.bundled
        let flux = catalog.variants.filter { $0.engine == .flux2 }
        let fourB = flux.filter { $0.family == .klein4B }
        XCTAssertEqual(fourB.map(\.id), ["flux2-klein-4b-q4", "flux2-klein-4b-q8", "flux2-klein-4b-bf16"])
        XCTAssertEqual(catalog.variants.filter { $0.engine != .flux2 }.map(\.id), ["realesrgan-x4plus", "sam2-1-tiny",
                                                                                         "sam2-1-baseplus", "sam2-1-large", "lama",
                                                                                         "zimage-turbo", "zimage-turbo-bf16",
                                                                                         "zimage-base", "zimage-beyond-reality"])
        for variant in flux {
            XCTAssertEqual(variant.tasks, Set(ImageTask.allCases.filter { $0.engine == .flux2 }))
            XCTAssertEqual(variant.tasks, [.create, .replace, .remove, .instruct, .extend])
            XCTAssertEqual(variant.defaultSteps, 4)
        }
        for variant in fourB { XCTAssertEqual(variant.licence, "Apache-2.0") }
    }

    /// Extend's peaks from the spike (`2026-12-21-extend-canvas-design.md`), written out.
    func testBundledVariantsListExtendWithTheSpikePeaks() throws {
        let expected: [String: [Int: Int64]] = [
            "flux2-klein-4b-q4": [512: 8_871_248_784, 768: 12_207_981_504, 1024: 17_849_796_456, 1536: 33_689_846_792],
            "flux2-klein-4b-q8": [512: 10_351_740_512, 768: 13_180_257_840, 1024: 17_849_796_456, 1536: 33_689_682_904],
            "flux2-klein-4b-bf16": [512: 14_248_221_152, 768: 16_627_800_592, 1024: 21_261_917_816,
                                    1536: 33_689_863_152],
        ]
        for (id, peaks) in expected {
            let variant = try XCTUnwrap(ModelCatalog.bundled.variant(id: id))
            XCTAssertTrue(variant.tasks.contains(.extend), id)
            XCTAssertEqual(variant.peaks.filter { $0.kind == .extend }.count, 4, id)
            for (side, bytes) in peaks { XCTAssertEqual(variant.peak(kind: .extend, side: side), bytes, "\(id) \(side)") }
        }
    }

    func testRejectsBadRevision() {
        assertRejects(.invalidRevision("main"), components: [component("c", revision: "main")])
    }

    func testRejectsBadHash() {
        let short = String(repeating: "b", count: 63)
        assertRejects(.invalidHash(short), components: [component("c", files: [file("w", sha: short)])])
        let upper = String(repeating: "B", count: 64)
        assertRejects(.invalidHash(upper), components: [component("c", files: [file("w", sha: upper)])])
    }

    func testRejectsUnsafePath() {
        // A combining mark after "/" or "\\" makes one character of it; the bytes still separate.
        for path in ["../x", "/etc/x", "a/../../b", "", "a//b", "./a", "../\u{301}x", "/\u{301}etc", "a\\\u{301}b"] {
            assertRejects(.unsafePath(path), components: [component("c", files: [file(path)])])
            assertRejects(.unsafePath(path), components: [component("c", installPath: path)])
            assertRejects(.unsafePath(path), components: [component("c", files: [file("w", installName: path)])])
        }
    }

    func testAcceptsNestedRelativePaths() throws {
        let catalog = try decode(components: [component("c", installPath: "org/repo-vae",
                                                        files: [file("vae/config.json", installName: "config.json")])],
                                 variants: [variant("v", components: ["c"])])
        XCTAssertEqual(catalog.components[0].files[0].installName, "config.json")
    }

    func testRejectsDuplicateID() {
        assertRejects(.duplicateID("c"), components: [component("c"), component("c")])
        assertRejects(.duplicateID("v"), components: [component("c")],
                      variants: [variant("v", components: ["c"]), variant("v", components: ["c"])])
    }

    func testRejectsRepoThatIsNotOwnerSlashName() {
        for repo in ["", "name", "a/b/c", "/name", "owner/", "a b/c", "a/b c", "../x", "a/..", "a/b..c", "./x", "a//b"] {
            assertRejects(.invalidRepo(repo), components: [component("c", repo: repo)])
        }
        XCTAssertNoThrow(try decode(components: [component("c", repo: "black-forest-labs/FLUX.2-klein-4B")],
                                    variants: [variant("v", components: ["c"])]))
    }

    func testRejectsAComponentWithoutFiles() {
        assertRejects(.incomplete("c"), components: [component("c", files: [])])
    }

    func testRejectsAVariantWithoutComponentsTasksOrSteps() {
        assertRejects(.incomplete("v"), components: [component("c")], variants: [variant("v", components: [])])
        assertRejects(.incomplete("v"), components: [component("c")], variants: [variant("v", components: ["c"], tasks: [])])
        assertRejects(.incomplete("v"), components: [component("c")], variants: [variant("v", components: ["c"], steps: 0)])
        assertRejects(.incomplete("v"), components: [component("c")], variants: [variant("v", components: ["c"], steps: -4)])
    }

    func testRejectsTheSameInstallPathTwice() {
        assertRejects(.overlappingInstallPath("b"),
                      components: [component("a", installPath: "org/m"), component("b", installPath: "org/m")])
    }

    func testRejectsNestedInstallPaths() {
        assertRejects(.overlappingInstallPath("b"),
                      components: [component("a", installPath: "org/m"), component("b", installPath: "org/m/vae")])
        assertRejects(.overlappingInstallPath("b"),
                      components: [component("a", installPath: "org/m/vae"), component("b", installPath: "org/m")])
    }

    func testAcceptsSiblingInstallPathsThatShareACharacterPrefix() throws {
        let catalog = try decode(components: [component("a", installPath: "org/model"), component("b", installPath: "org/model-vae")],
                                 variants: [variant("v", components: ["a", "b"])])
        XCTAssertEqual(catalog.components.count, 2)
    }

    func testRejectsTwoFilesInstallingToTheSamePlace() {
        assertRejects(.duplicateInstallFile("c"), components: [component("c", files: [file("a.bin"), file("a.bin")])])
        assertRejects(.duplicateInstallFile("c"),
                      components: [component("c", files: [file("a/config.json", installName: "config.json"), file("config.json")])])
    }

    func testRejectsMalformedJSON() {
        XCTAssertThrowsError(try ModelCatalog.decode(Data("{\"components\": 1}".utf8))) {
            XCTAssertEqual($0 as? CatalogError, .malformed) }
    }

    func testDownloadSizeSumsFiles() throws {
        let catalog = try decode(
            components: [component("a", files: [file("x", size: 100), file("y", size: 23)]),
                         component("b", files: [file("z", size: 7)])],
            variants: [variant("v", components: ["a", "b", "a"]), variant("w", components: ["b"])])
        XCTAssertEqual(catalog.downloadSize(of: try XCTUnwrap(catalog.variant(id: "v"))), 130)   // "a" counted once
        XCTAssertEqual(catalog.downloadSize(of: try XCTUnwrap(catalog.variant(id: "w"))), 7)
        XCTAssertEqual(catalog.components(of: try XCTUnwrap(catalog.variant(id: "v"))).map(\.id), ["a", "b"])
        XCTAssertNil(catalog.variant(id: "nope"))
    }

    func testUnknownComponentRejected() {
        assertRejects(.unknownComponent("nope"), components: [component("c")],
                      variants: [variant("v", components: ["c", "nope"])])
    }

    func testPeakLookup() throws {
        let catalog = try decode(components: [component("c")], variants: [variant("v", components: ["c"])])
        let variant = try XCTUnwrap(catalog.variant(id: "v"))
        XCTAssertEqual(variant.peak(kind: .create, side: 512), 1000)
        XCTAssertNil(variant.peak(kind: .create, side: 768))
        XCTAssertNil(variant.peak(kind: .replace, side: 512))
        XCTAssertThrowsError(try variant.requirePeak(kind: .instruct, side: 768)) {
            XCTAssertEqual($0 as? CatalogError, .missingPeak("v/instruct/768")) }
    }

    /// Every (variant, kind, side) the work-size table can reach. On each tier the preferred variant and every
    /// fallback below it (bf16 → q8 → q4) are tried from that tier's maximum side down to 512.
    func testEveryReachableSizeHasAPeak() throws {
        let ladder = [2048, 1536, 1024, 768, 512]
        let catalog = ModelCatalog.bundled
        for tier in MemoryTier.allCases {
            guard let preferredID = WorkSizes.preferredVariantID(tier: tier) else { continue }
            let top = try XCTUnwrap(WorkSizes.variantLadder.firstIndex(of: preferredID))
            for id in WorkSizes.variantLadder[...top] {
                let variant = try XCTUnwrap(catalog.variant(id: id))
                for kind in WorkKind.allCases where kind != .reference { // reference: ReferenceImageTests
                    for style in Style.allCases {
                        let maxSide = try XCTUnwrap(WorkSizes.maxSide(tier: tier, kind: kind, style: style))
                        for side in ladder where side <= maxSide {
                            XCTAssertNoThrow(try variant.requirePeak(kind: kind, side: side), "\(id) \(kind) \(side)")
                        }
                    }
                }
            }
        }
    }
}
