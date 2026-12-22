import XCTest
@testable import ImagenCore

/// The catalog's third engine: the Core ML segmenter (SAM 2.1 Tiny) for click-to-select, nine plain pinned files, and
/// the rules that keep it apart from FLUX and the upscaler.
extension ModelCatalogTests {
    static let samID = "sam2-1-tiny"

    func testSelectIsASizelessTaskOfTheSegmenter() {
        XCTAssertEqual(ImageTask.select.rawValue, "select")
        XCTAssertEqual(ImageTask.select.engine, .coreMLSegmenter)
        XCTAssertEqual(ImageTask.select.workKind, .select)
        XCTAssertEqual(WorkKind.select.rawValue, "select")
        XCTAssertTrue(WorkKind.select.isSizeless)
        XCTAssertEqual(ModelEngine.coreMLSegmenter.rawValue, "coreml-segmenter")
        XCTAssertEqual(ComponentRole.segmenter.rawValue, "segmenter")
        XCTAssertTrue(ModelEngine.coreMLSegmenter.isCoreML)
        XCTAssertTrue(ModelEngine.coreMLUpscaler.isCoreML)
        XCTAssertFalse(ModelEngine.flux2.isCoreML)
    }

    func testBundledSegmenterIsPinnedExactly() throws {
        let catalog = ModelCatalog.bundled
        let variant = try XCTUnwrap(catalog.variant(id: Self.samID))
        XCTAssertEqual(variant.displayName, "SAM 2.1 Tiny")
        XCTAssertEqual(variant.engine, .coreMLSegmenter)
        XCTAssertEqual(variant.quantization, .fp16)
        XCTAssertEqual(variant.licence, "Apache-2.0")
        XCTAssertEqual(variant.licenceURL.absoluteString,
                       "https://github.com/facebookresearch/sam2/blob/0c5f8c54321b08c451d7680e12892f8017f819ca/LICENSE")
        XCTAssertEqual(variant.copyright, "© Meta Platforms, Inc. and affiliates")
        XCTAssertEqual(variant.componentIDs, ["segmenter-sam2-1-tiny"])
        XCTAssertEqual(variant.peaks, [PeakMemory(kind: .select, side: 0, bytes: 536_870_912)])
        XCTAssertEqual(variant.defaultSteps, 1)
        XCTAssertEqual(variant.tasks, [.select])
        XCTAssertNil(variant.needsAccount)
        XCTAssertFalse(variant.hasProvisionalPeaks, "measured: SelectGPUTests/testPeak")
        XCTAssertEqual(catalog.variants.map(\.id).suffix(8), [Self.samID, "sam2-1-baseplus", "sam2-1-large", "lama", "zimage-turbo",
                                                         "zimage-turbo-bf16", "zimage-base", "zimage-beyond-reality"],
                       "listed after the upscaler, smallest first, before Z-Image")
        XCTAssertEqual(catalog.downloadSize(of: variant), 79_644_968)

        let component = try XCTUnwrap(catalog.components(of: variant).first)
        XCTAssertEqual(component.id, "segmenter-sam2-1-tiny")
        XCTAssertEqual(component.role, .segmenter)
        XCTAssertEqual(component.repo, "apple/coreml-sam2.1-tiny")
        XCTAssertEqual(component.revision, "39ae0a8a83e5e6cd196e804bf7cccc5f8171f306")
        XCTAssertEqual(component.installPath, "segmenters/sam2-1-tiny")
        func package(_ name: String, manifest: String, model: (Int64, String), weights: (Int64, String)) -> [ModelFile] {
            let top = "SAM2_1Tiny\(name)FLOAT16.mlpackage"
            return [ModelFile(path: "\(top)/Manifest.json", size: 617, sha256: manifest),
                    ModelFile(path: "\(top)/Data/com.apple.CoreML/model.mlmodel", size: model.0, sha256: model.1),
                    ModelFile(path: "\(top)/Data/com.apple.CoreML/weights/weight.bin", size: weights.0, sha256: weights.1)]
        }
        let expected = package("ImageEncoder",
                               manifest: "dd72aa75e3f2f92d0653696bf4d8350d87690d92b116b34912fe640f2b116e08",
                               model: (154_372, "6cbc50301ee3ff4a9366083f9647e1f06762759542d8dd0fac394ebc3682cce7"),
                               weights: (67_069_504, "eab96eb8ff35720c79eedc0cac2a4ef32d685f9c994c39736027078528c48a97"))
            + package("PromptEncoder",
                      manifest: "0c0f9b80f0445017dac52f81e93aeb50b9c2c9918708c882df4a65671fda2bd4",
                      model: (20_618, "3a83c167d8bd63e80f86349a78c2ab0527ce97eca1f848a4ce57fe5351241fa3"),
                      weights: (2_101_056, "af466cf28ef8838f409c2bfd8cc0049b9efbf9db335d60a57dbfc5160af883f2"))
            + package("MaskDecoder",
                      manifest: "dc6121b61ac560498080d55f9d5fb293cdb305f942a85adb5b71dc8e9d14a8aa",
                      model: (75_167, "4601f302d4c6936e15de3a22089c2afe1fa009ef703f82147ff829b4be677577"),
                      weights: (10_222_400, "f5a8635981199fa1199007ed6798c61a326288548b74553b3c2ddb932fcdc8de"))
        XCTAssertEqual(component.files, expected)
        XCTAssertEqual(component.files.count, 9)
        XCTAssertTrue(component.files.allSatisfy { $0.unpack == nil && $0.installName == nil })
        XCTAssertEqual(component.installedFiles, component.files)
    }

    func segmenterComponent(_ id: String = "s", role: String = "segmenter") -> [String: Any] {
        ["id": id, "role": role, "repo": "org/sam", "revision": Self.rev, "installPath": "segmenters/\(id)",
         "files": [file("E.mlpackage/Manifest.json"), file("E.mlpackage/Data/weight.bin")]]
    }

    func segmenterVariant(_ id: String = "sam", components: [String] = ["s"], quantization: String = "fp16",
                          steps: Int = 1, tasks: [String] = ["select"], peaks: [[String: Any]]? = nil) -> [String: Any] {
        ["id": id, "displayName": id, "engine": "coreml-segmenter", "quantization": quantization, "licence": "Apache-2.0",
         "licenceURL": "https://example.com/LICENSE", "copyright": "© Someone", "componentIDs": components,
         "peaks": peaks ?? [["kind": "select", "side": 0, "bytes": 1000]], "defaultSteps": steps, "tasks": tasks]
    }

    func testAcceptsASegmenterBesideFluxAndTheUpscaler() throws {
        let catalog = try decode(components: [component("c"), upscalerComponent(), segmenterComponent()],
                                 variants: [variant("v", components: ["c"]), upscalerVariant(), segmenterVariant()])
        XCTAssertEqual(catalog.variant(id: "sam")?.engine, .coreMLSegmenter)
        XCTAssertEqual(catalog.variant(id: "sam")?.tasks, [.select])
        XCTAssertEqual(catalog.components[2].role, .segmenter)
    }

    func testSelectStaysWithTheSegmenter() {
        let all = [component("c"), upscalerComponent(), segmenterComponent()]
        assertRejects(.wrongEngine("v"), components: all,
                      variants: [variant("v", components: ["c"], tasks: ["create", "select"])])
        assertRejects(.wrongEngine("up"), components: all, variants: [upscalerVariant(tasks: ["upscale", "select"])])
        assertRejects(.wrongEngine("sam"), components: all, variants: [segmenterVariant(tasks: ["select", "replace"])])
        assertRejects(.wrongEngine("sam"), components: all, variants: [segmenterVariant(tasks: ["select", "upscale"])])
        assertRejects(.wrongEngine("sam"), components: all, variants: [segmenterVariant(tasks: ["replace"])])
    }

    func testTheSegmenterKeepsToItsQuantizationStepsAndComponent() {
        let all = [component("c"), upscalerComponent(), segmenterComponent(), segmenterComponent("s2")]
        assertRejects(.wrongEngine("sam"), components: all, variants: [segmenterVariant(quantization: "q8")])
        assertRejects(.wrongEngine("sam"), components: all, variants: [segmenterVariant(steps: 4)])
        assertRejects(.wrongEngine("sam"), components: all, variants: [segmenterVariant(components: ["s", "s2"])])
        assertRejects(.wrongEngine("sam"), components: all, variants: [segmenterVariant(components: ["u"])])
        assertRejects(.wrongEngine("sam"), components: all, variants: [segmenterVariant(components: ["c"])])
        assertRejects(.wrongEngine("up"), components: all, variants: [upscalerVariant(components: ["s"])])
        assertRejects(.wrongEngine("v"), components: all, variants: [variant("v", components: ["c", "s"])])
        assertRejects(.wrongEngine("v"), components: [segmenterComponent("c")], variants: [variant("v", components: ["c"])])
        XCTAssertNoThrow(try decode(components: all, variants: [segmenterVariant()]))
    }

    func testTheSelectPeakIsAtSideZeroOnly() {
        assertRejects(.malformed, components: [segmenterComponent()],
                      variants: [segmenterVariant(peaks: [["kind": "select", "side": 512, "bytes": 1000]])])
        var fluxSelect = variant("v", components: ["c"])
        fluxSelect["peaks"] = [["kind": "select", "side": 0, "bytes": 1000]]
        XCTAssertNoThrow(try decode(components: [component("c")], variants: [fluxSelect]),
                         "a sizeless peak is well formed; the engine rule is about tasks")
    }
}
