import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore
import ImagenEngineCoreML
@testable import ImagenEngineMLX

/// Extend on this Mac's GPU, through `JobRunner` and the real engine. Opt-in and slow:
///
///     IMAGEN_MLX_TESTS=1 IMAGEN_CHECK_SOURCE=<photo.png> IMAGEN_CHECK_OUTPUT=<folder> \
///       swift test --filter ExtendGPUTests
///
/// `IMAGEN_MODELS_ROOT` overrides the models folder (read only: a test is skipped unless the tier's variant is
/// installed and checked, so nothing is hashed or written there); `IMAGEN_FORCED_TIER` the tier (default: this Mac's).
/// Each test asserts the saved size and that the original's pixels inside the blend ramp are untouched, prints its time
/// and peak, and copies the result to `IMAGEN_CHECK_OUTPUT` as `x-<case>-<variant>.png`, to look at.
final class ExtendGPUTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    private var modelsRoot: URL {
        environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? ModelStore.defaultRoot
    }

    private var tier: MemoryTier {
        environment["IMAGEN_FORCED_TIER"].flatMap(MemoryTier.init(rawValue:))
            ?? .tier(forPhysicalMemory: ProcessInfo.processInfo.physicalMemory)
    }

    private var output: URL {
        get throws {
            let path = try XCTUnwrap(environment["IMAGEN_CHECK_OUTPUT"], "set IMAGEN_CHECK_OUTPUT")
            let url = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
    }

    private var source: CGImage {
        get throws {
            let path = try XCTUnwrap(environment["IMAGEN_CHECK_SOURCE"], "set IMAGEN_CHECK_SOURCE")
            return try ImageLoader.load(URL(fileURLWithPath: path))
        }
    }

    override func setUp() async throws {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
        try XCTSkipUnless(environment["IMAGEN_CHECK_SOURCE"] != nil, "set IMAGEN_CHECK_SOURCE to a photo")
        let store = ModelStore(root: modelsRoot)
        let id = try XCTUnwrap(WorkSizes.preferredVariantID(tier: tier))
        let variant = try XCTUnwrap(ModelCatalog.bundled.variant(id: id))
        try XCTSkipUnless(store.isInstalled(variant, in: .bundled), "\(id) isn't installed and checked")
    }

    func testWider() async throws {
        try await extend(try source, .wider, name: "wider")
    }

    func testZoomOut() async throws {
        try await extend(try source, .zoomOut, name: "zoomOut")
    }

    /// A 3:1 strip zoomed out: the thinnest first pass the tier's side allows (about 1536 × 320 at 1536). At a side
    /// where it would be under a model size, Zoom out is unavailable, as for a 10:1 panorama at every side.
    func testLongStripZoomOut() async throws {
        let photo = try source
        let strip = try XCTUnwrap(photo.cropping(to: CGRect(x: 0, y: photo.height / 3, width: photo.width,
                                                            height: photo.width / 3)))
        let long = try XCTUnwrap(Scaler.rgba(strip, size: CGSize(width: 1500, height: 500)))
        let side = try XCTUnwrap(WorkSizes.maxSide(tier: tier, kind: .extend, style: .standard))
        // At 768 the work source would be under 64 px first (imageTooThin); from 1024 up the first pass is too thin.
        let thin: Set<ExtendUnavailable> = [.canvasTooThin, .imageTooThin]
        let panorama = ExtendGeometry.availability(source: CGSize(width: 2000, height: 200), side: side)[.zoomOut] ?? nil
        XCTAssertTrue(panorama.map(thin.contains) ?? false, "2000 × 200 Zoom out at \(side): \(String(describing: panorama))")
        if case let .failure(reason) = ExtendGeometry.plan(source: CGSize(width: 1500, height: 500), layout: .zoomOut,
                                                           side: side) {
            XCTAssertTrue(thin.contains(reason), "\(reason)")
            throw XCTSkip("Zoom out on 1500 × 500 isn't offered at side \(side)")
        }
        try await extend(long, .zoomOut, name: "strip-zoomOut")
    }

    /// A source whose sides aren't multiples of 32, placed at odd offsets.
    func testOddSizeTaller() async throws {
        let photo = try source
        let odd = try XCTUnwrap(photo.cropping(to: CGRect(x: 7, y: 11, width: min(1001, photo.width - 7),
                                                          height: min(777, photo.height - 11))))
        try await extend(odd, .taller, name: "odd-taller")
    }

    private func extend(_ original: CGImage, _ layout: ExtendLayout, name: String) async throws {
        let runner = try makeRunner()
        let events = ExtendEvents()
        let started = Date()
        let result = try await runner.run(JobRequest(task: .extend, style: .standard, prompt: "", source: original,
                                                     layout: layout, seed: 1)) { events.append($0) }
        let seconds = Date().timeIntervalSince(started)
        let saved = try ImageLoader.load(result.file)

        // The side the job worked at: the tier's, or a smaller one the memory guard stepped down to, whose plan gives
        // the saved size (several sides can give the same final size, with different work scales and ramps).
        let size = CGSize(width: original.width, height: original.height)
        let tierSide = try XCTUnwrap(WorkSizes.maxSide(tier: tier, kind: .extend, style: .standard))
        let geometry = try XCTUnwrap([2048, 1536, 1024, 768, 512].filter { $0 <= tierSide }.lazy.compactMap {
            try? ExtendGeometry.plan(source: size, layout: layout, side: $0).get()
        }.first { $0.finalSize == CGSize(width: saved.width, height: saved.height) }, "no plan gives \(saved.width)×\(saved.height)")
        assertKeepIsUntouched(saved, original: original, geometry: geometry)

        let variant = events.variant ?? WorkSizes.preferredVariantID(tier: tier) ?? "?"
        let target = try output.appendingPathComponent("x-\(name)-\(variant).png")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: result.file, to: target)
        print(String(format: "check extend %@: %@ work %d×%d, %d pass(es), final %d×%d, %.1f s, peak %.2f GB, stepped down: %@",
                     name, variant, Int(geometry.workCanvas.width), Int(geometry.workCanvas.height), geometry.passes.count,
                     saved.width, saved.height, seconds, Double(ProcessPeak.bytes) / 1e9,
                     events.steppedDown ? "yes" : "no"))
    }

    /// Inside the ramp on every side that grew (and everywhere on the others), the saved pixels are the original's.
    private func assertKeepIsUntouched(_ saved: CGImage, original: CGImage, geometry: ExtendGeometry,
                                       file: StaticString = #filePath, line: UInt = #line) {
        guard geometry.outputScale == 1,
              let out = Compositor.rgbaBuffer(of: saved, width: saved.width, height: saved.height),
              let source = Compositor.rgbaBuffer(of: original, width: original.width, height: original.height) else {
            return XCTFail("can't compare", file: file, line: line)
        }
        let growing = geometry.passes.reduce(into: Set<ExtendEdge>()) { $0.formUnion($1.growing) }
        let band = Int((Double(geometry.ramp) / geometry.scale).rounded(.up)) + 1
        let left = growing.contains(.left) ? band : 0, right = growing.contains(.right) ? band : 0
        let top = growing.contains(.top) ? band : 0, bottom = growing.contains(.bottom) ? band : 0
        let originX = Int(geometry.originalRect.minX), originY = Int(geometry.originalRect.minY)
        var differing = 0
        for row in top..<(original.height - bottom) {
            for col in left..<(original.width - right) {
                let outIndex = ((originY + row) * saved.width + originX + col) * 4
                let srcIndex = (row * original.width + col) * 4
                if out[outIndex..<(outIndex + 4)] != source[srcIndex..<(srcIndex + 4)] { differing += 1 }
            }
        }
        XCTAssertEqual(differing, 0, "pixels of the original changed", file: file, line: line)
    }

    private func makeRunner() throws -> JobRunner {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-extend-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: work) }
        let images = work.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        return JobRunner(catalog: .bundled, memory: SystemMemoryProbe(), chosenTier: tier, store: ModelStore(root: modelsRoot),
                         engine: MLXImageEngine(), upscaler: CoreMLUpscaleEngine(), segmenter: NoSegmentEngine(), outputFolder: images,
                         history: HistoryStore(file: work.appendingPathComponent("history.json")))
    }
}

/// A job's events, from its callback.
private final class ExtendEvents: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var events: [JobEvent] = []

    func append(_ event: JobEvent) { lock.withLock { events.append(event) } }

    var steppedDown: Bool {
        lock.withLock { events.contains { if case .steppedDown = $0 { return true } else { return false } } }
    }

    var variant: String? {
        lock.withLock {
            for case let .steppedDown(plan, _) in events { return String(plan.split(separator: "@")[0]) }
            return nil
        }
    }
}
