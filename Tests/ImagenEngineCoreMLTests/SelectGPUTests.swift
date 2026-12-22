import CoreGraphics
import CoreML
import Foundation
import ImageIO
@testable import ImagenCore
@testable import ImagenEngineCoreML
import XCTest

/// Runs SAM 2.1 Tiny on this Mac's Neural Engine through `JobRunner`. Opt-in, because it needs the installed model:
///
///     IMAGEN_MLX_TESTS=1 swift test --filter SelectGPUTests
///
/// Downloads nothing: it skips unless SAM is installed under `IMAGEN_MODELS_ROOT` (default: the app's models folder).
/// Its files are hard-linked into a temporary models folder, so the compiled caches land there. `IMAGEN_CHECK_SOURCE`
/// (a photo) with `IMAGEN_CHECK_POINT` (`x,y` fractions) clicks a real photo; `IMAGEN_CHECK_OUTPUT` (a folder) keeps the
/// results as `s-<case>.png`. The peaks are read for the whole process, so run each peak test alone:
///
///     IMAGEN_MLX_TESTS=1 swift test --filter SelectGPUTests/testPeak
final class SelectGPUTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var root: URL!
    private let catalog = ModelCatalog.bundled
    private var variant: ModelVariant!

    override func setUpWithError() throws {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
        let installed = environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ModelStore.defaultRoot
        // IMAGEN_SELECT_VARIANT measures another SAM (scripts: Base+, Large); Tiny by default.
        variant = try XCTUnwrap(catalog.variant(id: environment["IMAGEN_SELECT_VARIANT"] ?? "sam2-1-tiny"))
        let store = ModelStore(root: installed)
        if environment["IMAGEN_MODELS_ROOT"] != nil, !store.isInstalled(variant, in: catalog),
           store.isPresent(variant, in: catalog) {
            // A scratch folder with the files in place: hash and stamp them as the app does (never the real folder).
            let checked = try runCheck(store.uncheckedComponents(of: variant, in: catalog), in: store)
            XCTAssertTrue(checked, "\(variant.id)'s files don't match the catalog")
        }
        try XCTSkipUnless(store.isInstalled(variant, in: catalog), "\(variant.id) isn't installed in \(installed.path)")
        root = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-select-gpu-\(UUID().uuidString)")
        let component = try XCTUnwrap(catalog.components(of: variant).first { $0.role == .segmenter })
        try ModelRootLink.link(installed.appendingPathComponent(component.installPath),
                               into: root.appendingPathComponent(component.installPath))
    }

    private func runCheck(_ components: [ModelComponent], in store: ModelStore) throws -> Bool {
        let done = expectation(description: "checked")
        let result = LockedBox(false)
        Task {
            result.value = (try? await ModelCheck.run(components, in: store) { _ in }) ?? false
            done.fulfill()
        }
        wait(for: [done], timeout: 600)
        return result.value
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func runner(_ segmenter: SegmentEngine) -> JobRunner {
        JobRunner(catalog: catalog, memory: SystemMemoryProbe(), chosenTier: nil, store: ModelStore(root: root),
                  engine: NoImageEngine(), upscaler: NoUpscaleEngine(), segmenter: segmenter,
                  outputFolder: root.appendingPathComponent("out"),
                  history: HistoryStore(file: root.appendingPathComponent("history.json")), faceDetector: { _ in false })
    }

    private func click(_ runner: JobRunner, _ image: CGImage, key: UUID, at point: CGPoint) async throws
        -> (region: RegionMask, seconds: Double) {
        let start = Date()
        let region = try await runner.select(image: image, key: key, at: point)
        return (try XCTUnwrap(region, "nothing found at \(point)"), Date().timeIntervalSince(start))
    }

    private static func seconds(_ value: Double) -> String { String(format: "%.2f", value) }

    // MARK: - Tests

    func testShapes() async throws {
        let scene = Shapes(width: 1024, height: 640)
        let jobs = runner(CoreMLSegmentEngine(catalog: catalog))
        let key = UUID()
        for (index, shape) in scene.shapes.enumerated() {
            let result = try await click(jobs, scene.image, key: key, at: shape.centre)
            let mask = result.region.rasterize(width: scene.width, height: scene.height, dilation: 0)
            let iou = Shapes.iou(mask, shape.pixels)
            print("SELECT \(shape.name): IoU \(String(format: "%.3f", iou)), score \(result.region.bestScore), "
                  + "\(Self.seconds(result.seconds)) s\(index == 0 ? " (first: compiles, loads, encodes)" : "")")
            XCTAssertGreaterThanOrEqual(iou, 0.9, shape.name)
            XCTAssertGreaterThanOrEqual(result.region.bestScore, 0.8, shape.name)
            try keep(scene.image, mask, "shape-\(shape.name)")
        }
        try await checkPhoto(jobs)
    }

    /// `IMAGEN_CHECK_SOURCE` clicked at `IMAGEN_CHECK_POINT`, kept as `s-photo.png` to look at.
    private func checkPhoto(_ jobs: JobRunner) async throws {
        guard let path = environment["IMAGEN_CHECK_SOURCE"] else { return }
        let photo = try ImageLoader.load(URL(fileURLWithPath: path))
        let fractions = (environment["IMAGEN_CHECK_POINT"] ?? "0.5,0.5").split(separator: ",").compactMap { Double($0) }
        let point = CGPoint(x: (fractions.first ?? 0.5) * Double(photo.width),
                            y: (fractions.dropFirst().first ?? 0.5) * Double(photo.height))
        let result = try await click(jobs, photo, key: UUID(), at: point)
        print("SELECT photo at \(point): score \(result.region.bestScore), coverage \(result.region.coverage), "
              + "\(Self.seconds(result.seconds)) s")
        try keep(photo, result.region.rasterize(width: photo.width, height: photo.height, dilation: 0), "photo")
    }

    func testEmbeddingReused() async throws {
        let encodes = Counter()
        let engine = CoreMLSegmentEngine(catalog: catalog, compile: { try await MLModel.compileModel(at: $0) },
                                         loader: { CountingSAMModels(try CoreMLSAMModels(packages: $0, units: $1),
                                                                     encodes: encodes) })
        let jobs = runner(engine), scene = Shapes(width: 1024, height: 640), key = UUID()
        _ = try await click(jobs, scene.image, key: key, at: scene.shapes[0].centre)
        let second = try await click(jobs, scene.image, key: key, at: scene.shapes[1].centre)
        print("SELECT second click on the same image: \(Self.seconds(second.seconds)) s")
        XCTAssertEqual(encodes.value, 1)
        XCTAssertLessThanOrEqual(second.seconds, 0.2)
    }

    func testCompiledCacheReused() async throws {
        let compiles = Counter()
        let compile: CompiledModelCache.Compile = { url in
            compiles.add()
            return try await MLModel.compileModel(at: url)
        }
        let loader: SAMLoader = { try CoreMLSAMModels(packages: $0, units: $1) }
        let scene = Shapes(width: 1024, height: 640)
        _ = try await click(runner(CoreMLSegmentEngine(catalog: catalog, compile: compile, loader: loader)),
                            scene.image, key: UUID(), at: scene.shapes[0].centre)
        XCTAssertEqual(compiles.value, 3, "one compile per package")
        let again = try await click(runner(CoreMLSegmentEngine(catalog: catalog, compile: compile, loader: loader)),
                                    scene.image, key: UUID(), at: scene.shapes[0].centre)
        print("SELECT a new engine's first click from the cache: \(Self.seconds(again.seconds)) s")
        XCTAssertEqual(compiles.value, 3, "a new engine uses the cached compiles")
        XCTAssertLessThan(again.seconds, 2)
    }

    func testCPUMatchesNeuralEngine() async throws {
        let scene = Shapes(width: 1024, height: 640), point = scene.shapes[0].centre
        let cpu = SAMComputeUnits(encoder: .cpuOnly, prompt: .cpuOnly, decoder: .cpuOnly)
        let ane = try await click(runner(CoreMLSegmentEngine(catalog: catalog)), scene.image, key: UUID(), at: point)
        let onCPU = try await click(runner(CoreMLSegmentEngine(catalog: catalog,
                                                               compile: { try await MLModel.compileModel(at: $0) },
                                                               loader: { packages, _ in
                                                                   try CoreMLSAMModels(packages: packages, units: cpu)
                                                               })),
                                    scene.image, key: UUID(), at: point)
        let iou = Shapes.iou(ane.region.rasterize(width: scene.width, height: scene.height, dilation: 0),
                             onCPU.region.rasterize(width: scene.width, height: scene.height, dilation: 0).map { $0 == 255 })
        print("SELECT CPU vs Neural Engine: scores \(ane.region.bestScore) / \(onCPU.region.bestScore), IoU \(iou)")
        XCTAssertEqual(ane.region.bestScore, onCPU.region.bestScore, accuracy: 0.02)
        XCTAssertGreaterThanOrEqual(iou, 0.98)
    }

    func testSparseEmbeddingShape() async throws {
        let component = try XCTUnwrap(catalog.components(of: variant).first)
        let folders = try SegmentHost.packageFolders(of: component)
        let folder = try XCTUnwrap(folders[.prompt])
        let compiled = try await MLModel.compileModel(at: root.appendingPathComponent(component.installPath)
            .appendingPathComponent(folder))
        defer { try? FileManager.default.removeItem(at: compiled) }
        let model = try MLModel(contentsOf: compiled)
        let points = try MLMultiArray(shape: [1, 1, 2], dataType: .float16)
        let labels = try MLMultiArray(shape: [1, 1], dataType: .float16)
        points[0] = 512
        points[1] = 512
        labels[0] = 1
        let input = try MLDictionaryFeatureProvider(dictionary: ["points": points, "labels": labels])
        let output = try await model.prediction(from: input)
        let sparse = try XCTUnwrap(output.featureValue(for: "sparse_embeddings")?.multiArrayValue)
        XCTAssertEqual(sparse.shape.map(\.intValue), [1, 2, 256], "one point plus the padding point")
    }

    /// A 4000 × 3000 image: a warm-up and ten clicks. The catalog takes the highest of three lone runs × 1.25 when it
    /// is over 0.4 GiB.
    func testPeak() async throws {
        let scene = Shapes(width: 4000, height: 3000)
        let before = ModelRootLink.footprint()
        let jobs = runner(CoreMLSegmentEngine(catalog: catalog)), key = UUID()
        try await jobs.prepareSelection(image: scene.image, key: key)
        for index in 0..<10 {
            let fraction = Double(index + 1) / 11
            _ = try await jobs.select(image: scene.image, key: key,
                                      at: CGPoint(x: fraction * 4000, y: (1 - fraction) * 3000))
        }
        let after = ModelRootLink.footprint()
        let peak = try XCTUnwrap(variant.peaks.first?.bytes)
        print("SELECT peak: \(after.peak) bytes (before \(before.peak), now \(after.current)); catalog \(peak)")
        XCTAssertLessThanOrEqual(after.peak, UInt64(peak), "the catalog's peak is too low")
    }

    /// The Replace job's mask at 64 MP with five selected regions: what `Mask.render` adds to the process.
    func testMaskRenderPeakAt64MP() throws {
        let size = CGSize(width: 8000, height: 8000)
        let layers: [MaskLayer] = try (0..<5).map { index in
            let logits = (0..<(256 * 256)).map { cell -> Float in
                let column = cell % 256, row = cell / 256
                return (index * 40..<index * 40 + 60).contains(column) && row > 30 + index * 20 ? 1 : -1
            }
            let region = try XCTUnwrap(RegionMask(point: CGPoint(x: (Double(index) * 40 + 30) * 8000 / 256, y: 7000),
                                                  imageSize: size, logits: [logits], scores: [0.9]))
            return .region(region, erases: index == 4)
        }
        let before = ModelRootLink.footprint()
        let start = Date()
        let mask = try Mask.render(layers, size: size)
        let after = ModelRootLink.footprint()
        print("SELECT mask render 64 MP, 5 regions: peak \(after.peak) (before \(before.peak), current before "
              + "\(before.current)), +\(Int64(after.peak) - Int64(before.current)) bytes over the start, "
              + "\(Self.seconds(Date().timeIntervalSince(start))) s")
        XCTAssertEqual(mask.width, 8000)
    }

    private func keep(_ image: CGImage, _ mask: [UInt8], _ name: String) throws {
        guard let folder = environment["IMAGEN_CHECK_OUTPUT"] else { return }
        try Shapes.overlay(image, mask).write(to: URL(fileURLWithPath: folder).appendingPathComponent("s-\(name).png"))
    }
}

/// A value set by a task and read after waiting for it.
private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
