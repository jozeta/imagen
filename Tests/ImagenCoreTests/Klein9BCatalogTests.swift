import XCTest
@testable import ImagenCore

/// FLUX.2 Klein 9B in the bundled catalog: two variants on the gated BFL transformer (8-bit quantized at load, and
/// bf16), the shared VAE and the Qwen3-8B 8-bit text encoder, with provisional peaks until they are measured.
final class Klein9BCatalogTests: XCTestCase {
    let catalog = ModelCatalog.bundled
    static let eightBit = "flux2-klein-9b-q8", bf16 = "flux2-klein-9b-bf16"

    func testBothVariantsAreListedAfterThe4BOnes() {
        XCTAssertEqual(catalog.variants.map(\.id), ["flux2-klein-4b-q4", "flux2-klein-4b-q8", "flux2-klein-4b-bf16",
                                                    Self.eightBit, Self.bf16])
    }

    func testTheyNeedAnAccountAndCarryTheNonCommercialLicence() throws {
        for (id, name, quantization) in [(Self.eightBit, "FLUX.2 Klein 9B (8-bit)", Quantization.q8),
                                         (Self.bf16, "FLUX.2 Klein 9B (bf16)", .bf16)] {
            let variant = try XCTUnwrap(catalog.variant(id: id))
            XCTAssertEqual(variant.displayName, name)
            XCTAssertEqual(variant.quantization, quantization)
            XCTAssertEqual(variant.family, .klein9B)
            XCTAssertEqual(variant.needsAccount, true)
            XCTAssertEqual(variant.licence, "FLUX Non-Commercial")
            XCTAssertEqual(variant.licenceURL.absoluteString, "https://huggingface.co/black-forest-labs/FLUX.2-klein-9B/blob/"
                           + "1498bcb8aaebb230bae82c34b02ecc4087beebac/LICENSE.md")
            XCTAssertEqual(variant.tasks, Set(ImageTask.allCases), "the same tasks as 4B, Extend included")
            XCTAssertEqual(variant.defaultSteps, 4)
            XCTAssertEqual(variant.componentIDs, ["transformer-9b-bf16", "vae", "text-encoder-8b-8bit"])
            XCTAssertTrue(variant.hasProvisionalPeaks)
        }
        for variant in catalog.variants where variant.family == .klein4B {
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
        for id in [Self.eightBit, Self.bf16] {
            XCTAssertEqual(catalog.downloadSize(of: try XCTUnwrap(catalog.variant(id: id))), 27_042_645_686)
        }
    }

    /// The provisional peaks, until measured on a Mac with the model (`Klein9BPeakTests`): for every cell the 4B row of
    /// the same quantization has, its measured peak plus the larger transformer and text encoder (bytes from the
    /// catalog's file sizes; an 8-bit transformer counts half the bf16 file), plus 25 %, rounded up. ✨ Improve loads
    /// only the encoder, so only the encoder is added there.
    func testProvisionalPeaksFollowTheDocumentedRule() throws {
        func bytes(_ id: String) throws -> Int64 {
            try XCTUnwrap(catalog.components.first { $0.id == id }).files.reduce(Int64(0)) { $0 + $1.size }
        }
        let encoder = try bytes("text-encoder-8b-8bit") - bytes("text-encoder-8bit")
        let nineB = try bytes("transformer-9b-bf16")
        let pairs: [(String, String, Int64)] = [ // swiftlint:disable:this large_tuple
            (Self.eightBit, "flux2-klein-4b-q8", nineB / 2 - (try bytes("transformer-int8"))),
            (Self.bf16, "flux2-klein-4b-bf16", nineB - (try bytes("transformer-bf16"))),
        ]
        for (id, baseID, transformer) in pairs {
            let variant = try XCTUnwrap(catalog.variant(id: id))
            let base = try XCTUnwrap(catalog.variant(id: baseID))
            XCTAssertEqual(variant.peaks.map { "\($0.kind.rawValue)/\($0.side)" },
                           base.peaks.map { "\($0.kind.rawValue)/\($0.side)" }, "the same cells as \(baseID)")
            for peak in base.peaks {
                let added = peak.kind == .improve ? encoder : encoder + transformer
                let expected = ((peak.bytes + added) * 5 + 3) / 4
                XCTAssertEqual(variant.peak(kind: peak.kind, side: peak.side), expected,
                               "\(id) \(peak.kind.rawValue) \(peak.side)")
            }
        }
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
