import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import ImagenCore
import ImagenEngineCoreML
@testable import ImagenEngineMLX

/// Runs the real model on this Mac's GPU. Opt-in, because it needs the installed models and takes seconds to minutes:
///
///     IMAGEN_MLX_TESTS=1 swift test --filter MLXSmokeTests
///
/// `IMAGEN_MODELS_ROOT` overrides the models folder (default: the app's). The Replace/Remove check also needs
/// `IMAGEN_CHECK_SOURCE` (a photo), `IMAGEN_CHECK_MASK` (`x,y,width,height` of the object, top-left origin) and
/// `IMAGEN_CHECK_OUTPUT` (a folder for the results, to look at).
final class MLXSmokeTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    private var modelsRoot: URL {
        environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? ModelStore.defaultRoot
    }

    override func setUp() async throws {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
        // As the app does at launch: files without a verified stamp (an earlier version's markers) are hashed once.
        let store = ModelStore(root: modelsRoot)
        _ = try await ModelCheck.run(store.uncheckedComponents(in: .bundled), in: store) { _ in }
    }

    func testGeneratesSmallImage() async throws {
        let catalog = ModelCatalog.bundled
        let variant = try XCTUnwrap(catalog.variant(id: "flux2-klein-4b-q4"))
        XCTAssertTrue(ModelStore(root: modelsRoot).isInstalled(variant, in: catalog),
                      "flux2-klein-4b-q4 is not installed in \(modelsRoot.path)")
        let engine = MLXImageEngine(catalog: catalog)
        let request = EngineRequest(variant: variant, modelDirectory: modelsRoot, input: .text,
                                    prompt: "a red apple on a wooden table, photograph", width: 256, height: 256,
                                    steps: 4, seed: 42)
        let seen = Values()

        let image = try await engine.run(request) { seen.append($0) }

        XCTAssertEqual(image.width, 256)
        XCTAssertEqual(image.height, 256)
        XCTAssertEqual(seen.all.last, 1)
        if let output = environment["IMAGEN_CHECK_OUTPUT"] {
            try Self.write(image, to: URL(fileURLWithPath: output).appendingPathComponent("smoke-q4-256.png"))
        }
    }

    /// Cancelling after the first step stops the package within about a step; the next run loads the model again.
    func testCancelStopsTheRunAndTheNextRunWorks() async throws {
        let catalog = ModelCatalog.bundled
        let variant = try XCTUnwrap(catalog.variant(id: "flux2-klein-4b-q4"))
        let engine = MLXImageEngine(catalog: catalog)
        let firstStep = expectation(description: "first step")
        firstStep.assertForOverFulfill = false
        let request = EngineRequest(variant: variant, modelDirectory: modelsRoot, input: .text,
                                    prompt: "a lighthouse on a rocky coast at dusk", width: 1024, height: 1024,
                                    steps: 8, seed: 1)

        let job = Task { try await engine.run(request) { if $0 > 0 { firstStep.fulfill() } } }
        await fulfillment(of: [firstStep], timeout: 120)
        let cancelled = Date()
        job.cancel()
        do {
            _ = try await job.value
            XCTFail("expected CancellationError")
        } catch {
            XCTAssertTrue(error is CancellationError, "got \(error)")
        }
        let seconds = Date().timeIntervalSince(cancelled)
        print(String(format: "check cancel: stopped %.1f s after cancel", seconds))
        XCTAssertLessThan(seconds, 15)

        var small = request
        small.width = 256
        small.height = 256
        small.steps = 4
        let image = try await engine.run(small) { _ in }
        XCTAssertEqual(image.width, 256)
    }

    /// A cancel during model load and prompt encoding (0.3 s after start, before step 1) stops after the first step,
    /// well before a full run, instead of the package reloading what was freed and running every step.
    func testCancelBeforeTheFirstStepStopsEarly() async throws {
        let catalog = ModelCatalog.bundled
        let variant = try XCTUnwrap(catalog.variant(id: "flux2-klein-4b-q4"))
        let request = EngineRequest(variant: variant, modelDirectory: modelsRoot, input: .text,
                                    prompt: "a lighthouse on a rocky coast at dusk", width: 1024, height: 1024,
                                    steps: 8, seed: 1)

        // A full run from a fresh engine (model load included), for comparison.
        // The first engine is scoped so it is freed before the second exists: never two loaded pipelines.
        var started = Date()
        let full: TimeInterval
        do {
            let first = MLXImageEngine(catalog: catalog)
            _ = try await first.run(request) { _ in }
            full = Date().timeIntervalSince(started)
        }

        let seen = Values()
        let engine = MLXImageEngine(catalog: catalog)
        started = Date()
        let job = Task { try await engine.run(request) { seen.append($0) } }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(seen.all, [], "cancel must land before the first step")
        job.cancel()
        await XCTAssertThrowsCancellation(try await job.value)
        let cancelled = Date().timeIntervalSince(started)
        print(String(format: "check early cancel: full run %.1f s, cancelled run %.1f s, steps reported %d of 8",
                     full, cancelled, seen.all.count))
        XCTAssertLessThan(cancelled, full * 0.6)
        XCTAssertLessThan(seen.all.count, 8)
    }

    /// Replace ("a small wooden boat") and Remove over an object in a photo, through the whole `JobRunner` (crop →
    /// engine → blend back), q8 and bf16, two seeds each. Pixels away from the mask must stay byte-identical.
    func testReplaceAndRemoveThroughJobRunner() async throws {
        guard let source = environment["IMAGEN_CHECK_SOURCE"] else {
            throw XCTSkip("set IMAGEN_CHECK_SOURCE, IMAGEN_CHECK_MASK and IMAGEN_CHECK_OUTPUT to run the Replace/Remove check")
        }
        let maskRect = try Self.rect(XCTUnwrap(environment["IMAGEN_CHECK_MASK"], "set IMAGEN_CHECK_MASK"))
        let output = URL(fileURLWithPath: try XCTUnwrap(environment["IMAGEN_CHECK_OUTPUT"], "set IMAGEN_CHECK_OUTPUT"))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let image = try ImageLoader.load(URL(fileURLWithPath: source))
        let strokes = Self.fill(maskRect)
        let engine = MLXImageEngine()
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-check-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: work) }

        // Forcing the tier picks the variant: medium → q8, large → bf16 (edits at 1024 on both).
        for (tier, name) in [(MemoryTier.medium, "q8"), (.large, "bf16")] {
            let runner = try makeRunner(engine: engine, tier: tier, work: work.appendingPathComponent(name))
            for task in [ImageTask.replace, .remove] {
                for seed: UInt64 in [1, 2] {
                    let request = JobRequest(task: task, style: .standard, prompt: task == .replace ? "a small wooden boat" : "",
                                             source: image, strokes: strokes, seed: seed)
                    let started = Date()
                    let url = try await runner.run(request, events: { _ in }).file
                    let seconds = Date().timeIntervalSince(started)
                    let result = try ImageLoader.load(url)
                    XCTAssertEqual(result.width, image.width)
                    XCTAssertEqual(result.height, image.height)
                    let changed = try Self.changedPixels(image, result, outside: maskRect.insetBy(dx: -32, dy: -32))
                    XCTAssertEqual(changed, 0, "\(name) \(task) seed \(seed): pixels away from the mask changed")
                    let target = output.appendingPathComponent("\(name)-\(task.rawValue)-s\(seed).png")
                    try? FileManager.default.removeItem(at: target)
                    try FileManager.default.copyItem(at: url, to: target)
                    print(String(format: "check %@ %@ seed %llu: %.1f s, %d far pixels changed", name, task.rawValue,
                                 seed, seconds, changed))
                }
            }
        }
    }

    /// Two Create jobs back to back on one engine (the first one's model stays loaded): the second must not be made
    /// smaller when the first wasn't. Logs the free memory each decision reads. Tier: `IMAGEN_FORCED_TIER` (default medium).
    func testTwoCreateJobsBackToBackKeepTheirSize() async throws {
        let tier = environment["IMAGEN_FORCED_TIER"].flatMap(MemoryTier.init(rawValue:)) ?? .medium
        let probe = LoggingProbe()
        let engine = LoggingEngine(MLXImageEngine())
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-two-jobs-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: work) }
        let runner = try makeRunner(engine: engine, tier: tier, work: work, memory: probe)

        var steppedDown: [Bool] = []
        for (index, prompt) in ["a red apple on a wooden table", "a lighthouse on a rocky coast at dusk"].enumerated() {
            print("two-jobs: job \(index + 1) starts")
            let events = EventLog()
            let started = Date()
            let url = try await runner.run(JobRequest(task: .create, style: .standard, prompt: prompt, seed: 1),
                                           events: { events.append($0) }).file
            let image = try ImageLoader.load(url)
            let stepped = events.all.contains { if case .steppedDown = $0 { return true } else { return false } }
            steppedDown.append(stepped)
            print(String(format: "two-jobs: job %d done in %.1f s, %d × %d, stepped down: %@", index + 1,
                         Date().timeIntervalSince(started), image.width, image.height, stepped ? "yes" : "no"))
        }
        if steppedDown[0] == false {
            XCTAssertFalse(steppedDown[1], "the second job was made smaller than the first")
        }
    }

    private func makeRunner(engine: ImageEngine, tier: MemoryTier, work: URL) throws -> JobRunner {
        try makeRunner(engine: engine, tier: tier, work: work, memory: SystemMemoryProbe())
    }

    private func makeRunner(engine: ImageEngine, tier: MemoryTier, work: URL, memory: MemoryProbe) throws -> JobRunner {
        let store = ModelStore(root: modelsRoot)
        let outputFolder = work.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        return JobRunner(catalog: .bundled, memory: memory, chosenTier: tier, store: store, engine: engine,
                         upscaler: CoreMLUpscaleEngine(), segmenter: NoSegmentEngine(),
                         outputFolder: outputFolder, history: HistoryStore(file: work.appendingPathComponent("history.json")))
    }

    /// Horizontal brush strokes that paint the whole rectangle.
    private static func fill(_ rect: CGRect) -> [BrushStroke] {
        let radius: CGFloat = 24
        return stride(from: rect.minY + radius, through: rect.maxY - radius + 1, by: radius).map { row in
            BrushStroke(points: [CGPoint(x: rect.minX + radius, y: row), CGPoint(x: rect.maxX - radius, y: row)],
                        radius: radius, erases: false)
        }
    }

    private static func rect(_ text: String) throws -> CGRect {
        let values = text.split(separator: ",").compactMap { Double($0) }
        guard values.count == 4 else { throw CocoaError(.formatting) }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }

    /// Pixels outside `rect` (top-left origin) that differ between the two images.
    private static func changedPixels(_ original: CGImage, _ result: CGImage, outside rect: CGRect) throws -> Int {
        let first = try rgba(original), second = try rgba(result)
        var changed = 0
        for row in 0 ..< original.height {
            for column in 0 ..< original.width where !rect.contains(CGPoint(x: column, y: row)) {
                let index = (row * original.width + column) * 4
                if first[index ..< index + 3] != second[index ..< index + 3] { changed += 1 }
            }
        }
        return changed
    }

    private static func rgba(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx else { throw CocoaError(.fileReadCorruptFile) }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    private static func write(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}

/// The `--self-check` GPU probe. Opt-in like the other GPU tests (CI runners have no usable Metal GPU), but needs no
/// models.
final class GPUSelfCheckTests: XCTestCase {
    func testAddsOnTheGPU() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["IMAGEN_MLX_TESTS"] == "1",
                          "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
        XCTAssertTrue(GPUSelfCheck.run())
    }
}

/// This Mac's free memory, printed at every read.
private struct LoggingProbe: MemoryProbe {
    private let system = SystemMemoryProbe()
    var physicalMemory: UInt64 { system.physicalMemory }

    func availableMemory() -> UInt64 {
        let bytes = system.availableMemory()
        print(String(format: "two-jobs: availableMemory() = %.2f GiB", Double(bytes) / Double(1 << 30)))
        return bytes
    }
}

/// Forwards to the real engine and prints when the memory guard asks it to release its model.
private struct LoggingEngine: ImageEngine {
    let engine: ImageEngine
    init(_ engine: ImageEngine) { self.engine = engine }

    func run(_ request: EngineRequest, progress: @Sendable (Double) -> Void) async throws -> CGImage {
        print("two-jobs: engine runs \(request.variant.id) at \(request.width) × \(request.height)")
        return try await engine.run(request, progress: progress)
    }

    func improve(_ request: ImproveRequest, onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        try await engine.improve(request, onText: onText)
    }

    func releaseMemory() async {
        print("two-jobs: releaseMemory()")
        await engine.releaseMemory()
    }

    func heldModel() async -> HeldModel? {
        await engine.heldModel()
    }
}

/// Thread-safe list of a job's events.
private final class EventLog: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var events: [JobEvent] = []

    var all: [JobEvent] { lock.withLock { events } }
    func append(_ event: JobEvent) { lock.withLock { events.append(event) } }
}
