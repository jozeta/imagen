import XCTest
@testable import ImagenCore

/// The catalog's second engine: the Core ML upscaler, its archive and the rules that keep FLUX and it apart.
extension ModelCatalogTests {
    func testTasksAndKindsKnowTheirEngine() {
        XCTAssertEqual(ImageTask.upscale.rawValue, "upscale")
        XCTAssertEqual(ImageTask.upscale.workKind, .upscale)
        XCTAssertEqual(ImageTask.upscale.engine, .coreMLUpscaler)
        for task in ImageTask.allCases where task != .upscale && task != .select {
            XCTAssertEqual(task.engine, .flux2, "\(task)")
        }
        XCTAssertEqual(WorkKind.upscale.rawValue, "upscale")
        XCTAssertEqual(WorkKind.allCases.filter(\.isSizeless), [.improve, .upscale, .select, .erase])
        XCTAssertEqual(ModelEngine.coreMLUpscaler.rawValue, "coreml-upscaler")
        XCTAssertEqual(Quantization.fp16.rawValue, "fp16")
        XCTAssertEqual(ComponentRole.upscaler.rawValue, "upscaler")
    }

    func testBundledUpscalerIsPinnedExactly() throws {
        let catalog = ModelCatalog.bundled
        let variant = try XCTUnwrap(catalog.variant(id: "realesrgan-x4plus"))
        XCTAssertEqual(variant.displayName, "Real-ESRGAN x4plus")
        XCTAssertEqual(variant.engine, .coreMLUpscaler)
        XCTAssertEqual(variant.quantization, .fp16)
        XCTAssertEqual(variant.licence, "BSD-3-Clause")
        XCTAssertEqual(variant.licenceURL.absoluteString,
                       "https://github.com/xinntao/Real-ESRGAN/blob/a4abfb2979a7bbff3f69f58f58ae324608821e27/LICENSE")
        XCTAssertEqual(variant.copyright, "© 2021 Xintao Wang")
        XCTAssertEqual(variant.componentIDs, ["upscaler-realesrgan-x4plus"])
        XCTAssertEqual(variant.peaks, [PeakMemory(kind: .upscale, side: 0, bytes: 2_147_483_648)])
        XCTAssertEqual(variant.defaultSteps, 1)
        XCTAssertEqual(variant.tasks, [.upscale])
        XCTAssertNil(variant.needsAccount)
        for flux in catalog.variants where flux.engine == .flux2 { XCTAssertNil(flux.copyright) }

        let component = try XCTUnwrap(catalog.components(of: variant).first)
        XCTAssertEqual(component.id, "upscaler-realesrgan-x4plus")
        XCTAssertEqual(component.role, .upscaler)
        XCTAssertEqual(component.repo, "VincentGOURBIN/RealESRGAN-CoreML")
        XCTAssertEqual(component.revision, "da0d01ce79946e6a62563eaf900ff9844af1f67f")
        XCTAssertEqual(component.installPath, "upscalers/realesrgan-x4plus")
        let top = "RealESRGAN-x4plus.mlpackage"
        let inner = [
            ModelFile(path: "\(top)/Manifest.json", size: 617,
                      sha256: "080bb45dd81bab93748b9718a3dd5b5f35556cf12997c96610431fd2d4d3468f"),
            ModelFile(path: "\(top)/Data/com.apple.CoreML/model.mlmodel", size: 645_662,
                      sha256: "7c51349f28c7b3cc13d1d7174409bd222f29abf0fd030b6e741e2b3f6e13ce78"),
            ModelFile(path: "\(top)/Data/com.apple.CoreML/weights/weight.bin", size: 33_440_896,
                      sha256: "b0771b2a3874414cc1bc409300447a3398f8096fd92515b27f348d1137c6db3e"),
        ]
        XCTAssertEqual(component.files, [
            ModelFile(path: "RealESRGAN-x4plus.mlpackage.zip", size: 30_996_079,
                      sha256: "61d44a58bb8549a0c0485c95d2b384c598b48a648231206b3e7c2ac221e64599", unpack: inner),
        ])
        XCTAssertEqual(component.installedFiles.map(\.path), ["RealESRGAN-x4plus.mlpackage.zip"] + inner.map(\.path))
        XCTAssertEqual(component.files[0].unpackTopFolder, top)
    }

    func upscalerComponent(_ id: String = "u", files: [[String: Any]]? = nil, role: String = "upscaler") -> [String: Any] {
        ["id": id, "role": role, "repo": "org/up", "revision": Self.rev, "installPath": "upscalers/\(id)",
         "files": files ?? [zipFile()]]
    }

    func zipFile(_ path: String = "m.mlpackage.zip", inner: [[String: Any]]? = nil) -> [String: Any] {
        var json = file(path)
        json["unpack"] = inner ?? [file("m.mlpackage/Manifest.json"), file("m.mlpackage/Data/weight.bin")]
        return json
    }

    func upscalerVariant(_ id: String = "up", components: [String] = ["u"], quantization: String = "fp16", steps: Int = 1,
                         tasks: [String] = ["upscale"], peaks: [[String: Any]]? = nil) -> [String: Any] {
        ["id": id, "displayName": id, "engine": "coreml-upscaler", "quantization": quantization, "licence": "BSD-3-Clause",
         "licenceURL": "https://example.com/LICENSE", "copyright": "© 2021 Someone", "componentIDs": components,
         "peaks": peaks ?? [["kind": "upscale", "side": 0, "bytes": 1000]], "defaultSteps": steps, "tasks": tasks]
    }

    func testAcceptsAnUpscalerBesideAFluxVariant() throws {
        let catalog = try decode(components: [component("c"), upscalerComponent()],
                                 variants: [variant("v", components: ["c"]), upscalerVariant()])
        XCTAssertEqual(catalog.variant(id: "v")?.engine, .flux2, "no engine key means FLUX")
        XCTAssertEqual(catalog.variant(id: "up")?.engine, .coreMLUpscaler)
        XCTAssertEqual(catalog.variant(id: "up")?.copyright, "© 2021 Someone")
        XCTAssertEqual(catalog.components[1].installedFiles.map(\.path),
                       ["m.mlpackage.zip", "m.mlpackage/Manifest.json", "m.mlpackage/Data/weight.bin"])
        XCTAssertEqual(catalog.downloadSize(of: try XCTUnwrap(catalog.variant(id: "up"))), 10, "inner files aren't downloaded")
    }

    func testEnginesKeepToTheirOwnTasks() {
        let both = [component("c"), upscalerComponent()]
        assertRejects(.wrongEngine("v"), components: both,
                      variants: [variant("v", components: ["c"], tasks: ["create", "upscale"]), upscalerVariant()])
        assertRejects(.wrongEngine("up"), components: both,
                      variants: [variant("v", components: ["c"]), upscalerVariant(tasks: ["upscale", "create"])])
        assertRejects(.wrongEngine("up"), components: both,
                      variants: [variant("v", components: ["c"]), upscalerVariant(tasks: ["create"])])
    }

    func testEnginesKeepToTheirOwnQuantizationStepsAndComponents() {
        let both = [component("c"), upscalerComponent()]
        assertRejects(.wrongEngine("up"), components: both, variants: [upscalerVariant(quantization: "q8")])
        assertRejects(.wrongEngine("up"), components: both, variants: [upscalerVariant(steps: 4)])
        assertRejects(.wrongEngine("up"), components: both, variants: [upscalerVariant(components: ["c"])])
        assertRejects(.wrongEngine("up"), components: both, variants: [upscalerVariant(components: ["u", "c"])])
        var fp16 = variant("v", components: ["c"])
        fp16["quantization"] = "fp16"
        assertRejects(.wrongEngine("v"), components: both, variants: [fp16])
        assertRejects(.wrongEngine("v"), components: both, variants: [variant("v", components: ["c", "u"])])
        var named = variant("v", components: ["c"])
        named["engine"] = "flux2"
        XCTAssertNoThrow(try decode(components: both, variants: [named]))
        var unknown = variant("v", components: ["c"])
        unknown["engine"] = "onnx"
        assertRejects(.malformed, components: both, variants: [unknown])
    }

    func testSizelessKindsHaveTheirPeakAtSideZeroOnly() {
        let both = [component("c"), upscalerComponent()]
        assertRejects(.malformed, components: both,
                      variants: [upscalerVariant(peaks: [["kind": "upscale", "side": 512, "bytes": 1000]])])
        var extendAtZero = variant("v", components: ["c"])
        extendAtZero["peaks"] = [["kind": "extend", "side": 0, "bytes": 1000]]
        assertRejects(.malformed, components: both, variants: [extendAtZero])
    }

    func testArchivesAreZipsOneLevelDeepUnderOneTopFolder() {
        func rejects(_ archive: [String: Any], _ expected: CatalogError, line: UInt = #line) {
            assertRejects(expected, components: [upscalerComponent(files: [archive])], variants: [upscalerVariant()],
                          line: line)
        }
        var notZip = zipFile("m.bin")
        rejects(notZip, .badArchive("m.bin"))
        notZip = zipFile("m.zip", inner: [])
        rejects(notZip, .badArchive("m.zip"))
        var nested = file("m.mlpackage/inner.zip")
        nested["unpack"] = [file("m.mlpackage/x")]
        rejects(zipFile("m.zip", inner: [nested]), .badArchive("m.zip"))
        rejects(zipFile("m.zip", inner: [file("m.mlpackage/a", installName: "b")]), .badArchive("m.zip"))
        rejects(zipFile("m.zip", inner: [file("a.mlpackage/x"), file("b.mlpackage/y")]), .badArchive("m.zip"))
        rejects(zipFile("m.zip", inner: [file("loose.bin")]), .badArchive("m.zip"))
        rejects(zipFile("m.zip", inner: [file(".hidden/x")]), .badArchive("m.zip"))
        rejects(zipFile("m.zip", inner: [file("m.mlpackage/../x")]), .unsafePath("m.mlpackage/../x"))
        rejects(zipFile("m.zip", inner: [file("/m.mlpackage/x")]), .unsafePath("/m.mlpackage/x"))
        rejects(zipFile("m.zip", inner: [file("m.mlpackage/a\\b")]), .unsafePath("m.mlpackage/a\\b"))
        rejects(zipFile("m.zip", inner: [file("m.mlpackage/x", sha: "nothex")]), .invalidHash("nothex"))
        rejects(zipFile("m.zip", inner: [file("m.mlpackage/x"), file("m.mlpackage/x")]), .duplicateInstallFile("u"))
    }

    func testAnInnerFileCantCollideWithADownloadedFile() {
        let clash = [zipFile("m.zip", inner: [file("m.mlpackage/x")]), file("m.mlpackage/x")]
        assertRejects(.duplicateInstallFile("u"), components: [upscalerComponent(files: clash)],
                      variants: [upscalerVariant()])
        let insideTop = [zipFile("m.zip", inner: [file("m.mlpackage/x")]), file("m.mlpackage/other")]
        assertRejects(.duplicateInstallFile("u"), components: [upscalerComponent(files: insideTop)],
                      variants: [upscalerVariant()])
        let asTop = [zipFile("m.zip", inner: [file("m.mlpackage/x")]), file("m.mlpackage")]
        assertRejects(.duplicateInstallFile("u"), components: [upscalerComponent(files: asTop)],
                      variants: [upscalerVariant()])
    }

    func testAVariantWithoutAnEngineStillDecodesFromAnOlderCatalog() throws {
        var old = variant("v", components: ["c"])
        old.removeValue(forKey: "engine")
        let catalog = try decode(components: [component("c")], variants: [old])
        XCTAssertEqual(catalog.variants[0].engine, .flux2)
        XCTAssertNil(catalog.variants[0].copyright)
    }
}
