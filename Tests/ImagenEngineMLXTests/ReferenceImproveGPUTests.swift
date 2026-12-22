import CoreGraphics
import Darwin
import Foundation
import ImageIO
import XCTest
@testable import ImagenCore
import ImagenEngineCoreML
@testable import ImagenEngineMLX

/// Create with reference images and ✨ Improve prompt on this Mac's GPU, through `JobRunner` and the real engine.
/// Opt-in and slow; run one test per process so each printed peak is that test's own:
///
///     IMAGEN_MLX_TESTS=1 IMAGEN_CHECK_OUTPUT=<folder> \
///       IMAGEN_CHECK_REFERENCES=<man.png>,<armchair.png> \
///       swift test --filter ReferenceImproveGPUTests/testCreateWithTwoReferences
///     IMAGEN_MLX_TESTS=1 IMAGEN_CHECK_OUTPUT=<folder> swift test --filter ReferenceImproveGPUTests/testImprovePhoto
///
/// `IMAGEN_MODELS_ROOT` overrides the models folder; `IMAGEN_FORCED_TIER` the tier (default medium, so q8). Each test
/// prints its time and the process's peak memory footprint next to the catalog's peak, and writes its output to
/// `IMAGEN_CHECK_OUTPUT` as `r2-*.png` / `r2-*.txt`, to look at.
final class ReferenceImproveGPUTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    private var modelsRoot: URL {
        environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? ModelStore.defaultRoot
    }

    private var tier: MemoryTier { environment["IMAGEN_FORCED_TIER"].flatMap(MemoryTier.init(rawValue:)) ?? .medium }

    private var output: URL {
        get throws {
            let path = try XCTUnwrap(environment["IMAGEN_CHECK_OUTPUT"], "set IMAGEN_CHECK_OUTPUT")
            let url = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
    }

    override func setUp() async throws {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
        let store = ModelStore(root: modelsRoot)
        _ = try await ModelCheck.run(store.uncheckedComponents(in: .bundled), in: store) { _ in }
    }

    func testCreateWithTwoReferences() async throws {
        let paths = try XCTUnwrap(environment["IMAGEN_CHECK_REFERENCES"], "set IMAGEN_CHECK_REFERENCES")
            .split(separator: ",").map { URL(fileURLWithPath: String($0)) }
        let references = try paths.map { try ImageLoader.load($0) }
        let runner = try makeRunner()
        let events = Events()
        let request = JobRequest(task: .create, style: .standard,
                                 prompt: "the man from image 1 sitting in the armchair from image 2",
                                 references: references, seed: 42)

        let started = Date()
        let result = try await runner.run(request) { events.append($0) }
        let seconds = Date().timeIntervalSince(started)

        let image = try ImageLoader.load(result.file)
        let name = "r2-man-armchair-\(tier.rawValue)-\(image.width)"
        let target = try output.appendingPathComponent("\(name).png")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: result.file, to: target)
        let variant = try events.variant ?? preferred(style: .standard, kind: .reference).id
        let catalogPeak = ModelCatalog.bundled.variant(id: variant)?.peak(kind: .reference, side: image.width)
        print(String(format: "check r2 references: %@ %d×%d, %d refs, %.1f s, peak %@ (catalog %@), stepped down: %@",
                     variant, image.width, image.height, references.count, seconds, Self.gb(ProcessPeak.bytes),
                     catalogPeak.map(Self.gb) ?? "none", events.steppedDown ? "yes" : "no"))
    }

    func testImprovePhoto() async throws {
        try await improve("a black dog", style: .standard, name: "r2-improve-photo")
    }

    func testImproveManga() async throws {
        try await improve("a black dog", style: .mangaAnime, name: "r2-improve-manga")
    }

    func testImprovePoster() async throws {
        try await improve("a poster that says \"Open late\"", style: .poster, name: "r2-improve-poster")
    }

    /// Improve shares the package's text encoder object with generation: a Create right after it on the same engine
    /// still works (and an Improve after that too).
    func testImproveThenCreateOnOneEngine() async throws {
        let runner = try makeRunner()
        let improved = try await runner.improve(prompt: "a red apple", style: .standard) { _ in true }
        let result = try await runner.run(JobRequest(task: .create, style: .standard, prompt: improved, seed: 1)) { _ in }
        let image = try ImageLoader.load(result.file)
        let again = try await runner.improve(prompt: "a green pear", style: .watercolour) { _ in true }
        XCTAssertFalse(again.isEmpty)
        let target = try output.appendingPathComponent("r2-improve-then-create.png")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: result.file, to: target)
        print("check r2 improve then create: \(image.width)×\(image.height), peak \(Self.gb(ProcessPeak.bytes))\n"
              + "  improved: \(improved)\n  again: \(again)")
    }

    private func improve(_ prompt: String, style: Style, name: String) async throws {
        let runner = try makeRunner()
        let streamed = Events()
        let started = Date()
        let text = try await runner.improve(prompt: prompt, style: style) { streamed.appendText($0); return true }
        let seconds = Date().timeIntervalSince(started)

        XCTAssertFalse(text.isEmpty)
        XCTAssertEqual(streamed.texts.last, text, "the last streamed text is the answer")
        XCTAssertFalse(text.contains("<think>"))
        let variant = try preferred(style: style, kind: .improve)
        let catalogPeak = variant.peak(kind: .improve, side: 0)
        let report = """
            prompt: \(prompt)
            style: \(style.displayName)
            variant: \(variant.id) (the memory guard may have used a smaller one)
            seconds: \(String(format: "%.1f", seconds)), streamed updates: \(streamed.texts.count)
            process peak: \(Self.gb(ProcessPeak.bytes)), catalog: \(catalogPeak.map(Self.gb) ?? "none")

            \(text)

            """
        try report.write(to: output.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
        print("check r2 improve:\n\(report)")
    }

    /// The variant the selector prefers among the installed ones for this tier.
    private func preferred(style: Style, kind: WorkKind) throws -> ModelVariant {
        let installed = Set(ModelStore(root: modelsRoot).installedVariants(in: .bundled).map(\.id))
        return try ModelSelector.select(style: style, task: .create, kind: kind, tier: tier, catalog: .bundled,
                                        installed: installed).preferred
    }

    private func makeRunner() throws -> JobRunner {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-r2-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: work) }
        let images = work.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        return JobRunner(catalog: .bundled, memory: SystemMemoryProbe(), chosenTier: tier, store: ModelStore(root: modelsRoot),
                         engine: MLXImageEngine(), upscaler: CoreMLUpscaleEngine(), segmenter: NoSegmentEngine(), outputFolder: images,
                         history: HistoryStore(file: work.appendingPathComponent("history.json")))
    }

    private static func gb(_ bytes: Int64) -> String {
        String(format: "%.2f GB (%lld B)", Double(bytes) / 1e9, bytes)
    }
}

/// This process's peak physical footprint so far (what `/usr/bin/time -l` reports as "peak memory footprint").
enum ProcessPeak {
    static var bytes: Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.ledger_phys_footprint_peak) : -1
    }
}

/// A job's events and an Improve's streamed texts, from callbacks.
private final class Events: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var events: [JobEvent] = []
    private var storedTexts: [String] = []

    var texts: [String] { lock.withLock { storedTexts } }
    func appendText(_ text: String) { lock.withLock { storedTexts.append(text) } }

    func append(_ event: JobEvent) { lock.withLock { events.append(event) } }

    var steppedDown: Bool {
        lock.withLock { events.contains { if case .steppedDown = $0 { return true } else { return false } } }
    }

    /// The variant the job stepped down to, if it did.
    var variant: String? {
        lock.withLock {
            for case let .steppedDown(plan, _) in events { return String(plan.split(separator: "@")[0]) }
            return nil
        }
    }
}
