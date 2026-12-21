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

    func component(_ id: String, revision: String = rev, installPath: String = "org/repo",
                   files: [[String: Any]]? = nil) -> [String: Any] {
        ["id": id, "role": "transformer", "repo": "org/repo", "revision": revision, "installPath": installPath,
         "files": files ?? [file("w.safetensors")]]
    }

    func variant(_ id: String, components: [String]) -> [String: Any] {
        ["id": id, "displayName": id, "quantization": "q4", "licence": "Apache-2.0",
         "licenceURL": "https://example.com/LICENSE", "componentIDs": components,
         "peaks": [["kind": "create", "side": 512, "bytes": 1000]], "defaultSteps": 4,
         "tasks": ["create", "replace", "remove", "instruct"]]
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
        let all = catalog.components.flatMap(\.files).reduce(Int64(0)) { $0 + $1.size }
        XCTAssertEqual(all, 18_362_618_913)
    }

    func testBundledVariantsAreKleinWithEveryTask() {
        let catalog = ModelCatalog.bundled
        XCTAssertEqual(catalog.variants.map(\.id), ["flux2-klein-4b-q4", "flux2-klein-4b-q8", "flux2-klein-4b-bf16"])
        for variant in catalog.variants {
            XCTAssertEqual(variant.tasks, Set(ImageTask.allCases))
            XCTAssertEqual(variant.defaultSteps, 4)
            XCTAssertEqual(variant.licence, "Apache-2.0")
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
        for path in ["../x", "/etc/x", "a/../../b", "", "a//b", "./a"] {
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

    /// Every (variant, kind, side) the Global Constraints work-size table can reach. On each tier the preferred
    /// variant and every fallback below it (bf16 → q8 → q4) are tried from that tier's maximum side down to 512.
    func testEveryReachableSizeHasAPeak() throws {
        let order = ["flux2-klein-4b-q4", "flux2-klein-4b-q8", "flux2-klein-4b-bf16"]
        struct Tier {
            let preferred: Int   // index into `order`
            // Max sides: create (photo/cartoon/manga/art), create (text), replace/remove, instruct.
            let create, text, replace, instruct: Int
        }
        let tiers = [
            Tier(preferred: 0, create: 768, text: 768, replace: 768, instruct: 768),        // small
            Tier(preferred: 1, create: 1024, text: 1024, replace: 1024, instruct: 1024),    // medium
            Tier(preferred: 2, create: 1536, text: 1024, replace: 1024, instruct: 1024),    // large
            Tier(preferred: 2, create: 2048, text: 1024, replace: 1536, instruct: 1536),    // xlarge
        ]
        let ladder = [2048, 1536, 1024, 768, 512]
        let catalog = ModelCatalog.bundled
        for tier in tiers {
            let maxSides: [(WorkKind, Int)] = [(.create, tier.create), (.create, tier.text),
                                               (.replace, tier.replace), (.instruct, tier.instruct)]
            for id in order[...tier.preferred] {
                let variant = try XCTUnwrap(catalog.variant(id: id))
                for (kind, maxSide) in maxSides {
                    for side in ladder where side <= maxSide {
                        XCTAssertNoThrow(try variant.requirePeak(kind: kind, side: side), "\(id) \(kind) \(side)")
                    }
                }
            }
        }
    }
}
