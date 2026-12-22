import XCTest
@testable import ImagenCore

/// FLUX.2 Klein 9B in the bundled catalog: one variant on the gated BFL transformer (8-bit, quantized at load), the
/// shared VAE and the Qwen3-8B 8-bit text encoder, with peaks measured on a 64 GB Mac.
final class Klein9BCatalogTests: XCTestCase {
    let catalog = ModelCatalog.bundled
    static let nineB = "flux2-klein-9b-q8"

    /// One 9B variant: a bf16 twin on the same files would share every file (so removing either freed nothing) and
    /// reload the model between jobs.
    func testOneVariantIsListedAfterThe4BOnes() {
        XCTAssertEqual(catalog.variants.filter { $0.engine == .flux2 }.map(\.id),
                       ["flux2-klein-4b-q4", "flux2-klein-4b-q8", "flux2-klein-4b-bf16", Self.nineB])
    }

    func testTheyNeedAnAccountAndCarryTheNonCommercialLicence() throws {
        do {
            let variant = try XCTUnwrap(catalog.variant(id: Self.nineB))
            XCTAssertEqual(variant.displayName, "FLUX.2 Klein 9B")
            XCTAssertEqual(variant.quantization, .q8)
            XCTAssertEqual(variant.family, .klein9B)
            XCTAssertEqual(variant.needsAccount, true)
            XCTAssertEqual(variant.licence, "FLUX Non-Commercial")
            XCTAssertEqual(variant.licenceURL.absoluteString, "https://huggingface.co/black-forest-labs/FLUX.2-klein-9B/blob/"
                           + "1498bcb8aaebb230bae82c34b02ecc4087beebac/LICENSE.md")
            XCTAssertEqual(variant.tasks, Set(ImageTask.allCases.filter { $0.engine == .flux2 }),
                           "the same tasks as 4B, Extend included")
            XCTAssertEqual(variant.defaultSteps, 4)
            XCTAssertEqual(variant.componentIDs, ["transformer-9b-bf16", "vae", "text-encoder-8b-8bit"])
            XCTAssertFalse(variant.hasProvisionalPeaks, "measured")
        }
        for variant in catalog.variants where variant.engine == .flux2 && variant.family == .klein4B {
            XCTAssertNil(variant.needsAccount)
            XCTAssertFalse(variant.hasProvisionalPeaks)
        }
    }

    /// The family decides which model the package loads; a variant without one is Klein 4B.
    func testFamilyDefaultsToKlein4B() throws {
        var variant = try XCTUnwrap(catalog.variant(id: "flux2-klein-4b-q4"))
        XCTAssertEqual(variant.family, .klein4B)
        variant.declaredFamily = nil
        XCTAssertEqual(variant.family, .klein4B)
    }

    func testTheTransformerIsPinnedAtTheGatedRevision() throws {
        let component = try XCTUnwrap(catalog.components.first { $0.id == "transformer-9b-bf16" })
        XCTAssertEqual(component.role, .transformer)
        XCTAssertEqual(component.repo, "black-forest-labs/FLUX.2-klein-9B")
        XCTAssertEqual(component.revision, "1498bcb8aaebb230bae82c34b02ecc4087beebac")
        XCTAssertEqual(component.installPath, "black-forest-labs/FLUX.2-klein-9B-klein9b-bf16", "where the package looks")
        XCTAssertEqual(component.files, [
            ModelFile(path: "model_index.json", size: 446,
                      sha256: "51a76cb1cf3ed37423a1128c79c22faee8e6fbe7f5aaeb737f0a258930dbaac0"),
            ModelFile(path: "flux-2-klein-9b.safetensors", size: 18_157_185_168,
                      sha256: "0975d6b77b5f510b99547d6724a208e36527df654e8f6134f59ece3f9f30da58"),
        ])
    }

    func testTheTextEncoderIsQwen3_8B8Bit() throws {
        let component = try XCTUnwrap(catalog.components.first { $0.id == "text-encoder-8b-8bit" })
        XCTAssertEqual(component.role, .textEncoder)
        XCTAssertEqual(component.repo, "lmstudio-community/Qwen3-8B-MLX-8bit")
        XCTAssertEqual(component.revision, "fea44fa66d05dd6b86ed0e1b382369b2c7464fd3")
        XCTAssertEqual(component.installPath, "text-encoders/qwen3-8b-8bit")
        XCTAssertEqual(component.files.map(\.path), [
            "added_tokens.json", "config.json", "model.safetensors.index.json", "special_tokens_map.json",
            "tokenizer_config.json", "tokenizer.json", "vocab.json", "model-00001-of-00002.safetensors",
            "model-00002-of-00002.safetensors",
        ])
        XCTAssertEqual(component.files.reduce(Int64(0)) { $0 + $1.size }, 8_717_338_373)
    }

    func testDownloadSizes() throws {
        // Transformer 18,157,185,614 + VAE 168,121,699 + encoder 8,717,338,373.
        XCTAssertEqual(catalog.downloadSize(of: try XCTUnwrap(catalog.variant(id: Self.nineB))), 27_042_645_686)
    }

    /// The measured peaks (`scripts/measure-9b-peaks.sh`, two full runs on a 64 GB Mac; spec
    /// `docs/superpowers/specs/2026-12-22-klein-9b.md`): per cell the higher run plus the two runs' difference, so a
    /// noisy cell keeps its own spread on top of the guard's headroom. The same cells as 4B 8-bit.
    func testPeaksAreTheMeasuredOnes() throws {
        let expected: [(kind: String, side: Int, bytes: Int64)] = [ // swiftlint:disable:this large_tuple
            ("improve", 0, 9_358_105_896),
            ("create", 512, 14_689_946_720),
            ("create", 768, 18_217_831_016),
            ("create", 1024, 21_325_662_776),
            ("create", 1536, 31_958_748_088),
            ("create", 2048, 46_509_968_192),
            ("replace", 512, 14_550_665_760),
            ("replace", 768, 17_625_664_128),
            ("replace", 1024, 21_618_052_024),
            ("replace", 1536, 33_677_886_568),
            ("replace", 2048, 50_845_549_696),
            ("instruct", 512, 17_015_016_184),
            ("instruct", 768, 21_702_691_984),
            ("instruct", 1024, 24_279_304_856),
            ("instruct", 1536, 34_783_792_728),
            ("instruct", 2048, 44_196_531_056),
            ("reference", 512, 16_998_812_000),
            ("reference", 768, 20_253_002_392),
            ("reference", 1024, 24_420_797_104),
            ("extend", 512, 17_009_936_304),
            ("extend", 768, 19_697_109_944),
            ("extend", 1024, 23_683_697_664),
            ("extend", 1536, 35_055_438_416),
        ]
        let variant = try XCTUnwrap(catalog.variant(id: Self.nineB))
        let base = try XCTUnwrap(catalog.variant(id: "flux2-klein-4b-q8"))
        XCTAssertEqual(variant.peaks.map { "\($0.kind.rawValue)/\($0.side)" },
                       base.peaks.map { "\($0.kind.rawValue)/\($0.side)" }, "the same cells as 4B 8-bit")
        XCTAssertEqual(variant.peaks.map { "\($0.kind.rawValue)/\($0.side)=\($0.bytes)" },
                       expected.map { "\($0.kind)/\($0.side)=\($0.bytes)" })
    }

    func testProvisionalPeaksDecodeAndDefaultToMeasured() throws {
        let json = """
            {"components": [{"id": "c", "role": "transformer", "repo": "o/r", "revision": "\(String(repeating: "a", count: 40))",
              "installPath": "m/c", "files": [{"path": "w", "size": 1, "sha256": "\(String(repeating: "b", count: 64))"}]}],
             "variants": [
              {"id": "v", "displayName": "v", "quantization": "q8", "licence": "L", "licenceURL": "https://example.com/L",
               "componentIDs": ["c"], "peaks": [], "defaultSteps": 4, "tasks": ["create"], "family": "klein9B",
               "provisionalPeaks": true},
              {"id": "w", "displayName": "w", "quantization": "q8", "licence": "L", "licenceURL": "https://example.com/L",
               "componentIDs": ["c"], "peaks": [], "defaultSteps": 4, "tasks": ["create"]}]}
            """
        let decoded = try ModelCatalog.decode(Data(json.utf8))
        XCTAssertEqual(decoded.variant(id: "v")?.family, .klein9B)
        XCTAssertEqual(decoded.variant(id: "v")?.hasProvisionalPeaks, true)
        XCTAssertEqual(decoded.variant(id: "w")?.family, .klein4B)
        XCTAssertEqual(decoded.variant(id: "w")?.hasProvisionalPeaks, false)
    }
}
