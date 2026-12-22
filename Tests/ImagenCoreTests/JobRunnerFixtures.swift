import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Stands in for the model: returns a solid colour image of the requested size, waits until cancelled, or throws.
actor FakeEngine: ImageEngine {
    enum Mode {
        case solid(red: CGFloat, green: CGFloat, blue: CGFloat)
        case waitForCancel
        /// Ignores cancellation until the gate opens, like a model that is still loading; then returns an image.
        case holdUntil(Gate)
        case fail(FakeEngineError)
    }

    private let mode: Mode
    /// Free memory this engine's loaded model takes up, like the pipeline `PipelineHost` keeps between runs.
    private let memory: ResidentMemory?
    /// What `improve` streams (word by word) and returns, or the error it throws.
    private let improved: String
    private let improveFailure: Error?
    private(set) var requests: [EngineRequest] = []
    private(set) var improveRequests: [ImproveRequest] = []
    private(set) var releases = 0
    /// The variant the engine keeps loaded and its models folder: the last run's, until released.
    private var held: (variantID: String, root: URL)?
    /// A cancelled run still unloading: its memory is freed only once `heldModel()` answers (the real host waits for
    /// the unload before it does).
    private var unloading = false
    /// The gate of a `.holdUntil` run in progress: `heldModel()` waits for it, as the real host answers only after the
    /// run in progress.
    private var runInProgress: Gate?

    /// `held` starts the engine holding that variant from `heldRoot` (by default a folder no job uses).
    init(_ mode: Mode = .solid(red: 1, green: 0, blue: 0), memory: ResidentMemory? = nil, held: String? = nil,
         heldRoot: URL = URL(fileURLWithPath: "/nonexistent/earlier-models"),
         improved: String = "A black dog in a sunlit park, golden light.", improveFailure: Error? = nil) {
        self.mode = mode
        self.memory = memory
        self.held = held.map { ($0, heldRoot) }
        self.improved = improved
        self.improveFailure = improveFailure
    }

    /// Streams the text so far one word at a time; a `false` from `onText` stops it (`CancellationError`).
    func improve(_ request: ImproveRequest, onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        improveRequests.append(request)
        if let improveFailure { throw improveFailure }
        var sofar: [Substring] = []
        for word in improved.split(separator: " ") {
            sofar.append(word)
            guard onText(sofar.joined(separator: " ")) else { throw CancellationError() }
        }
        return improved
    }

    var started: Bool { !requests.isEmpty }

    func releaseMemory() async {
        releases += 1
        memory?.unload()
        held = nil
    }

    /// Starts the engine as if a cancelled run were still unloading the loaded model.
    func beginUnloading() {
        memory?.load()
        held = nil
        unloading = true
    }

    func heldModel() async -> HeldModel? {
        if let runInProgress { await runInProgress.wait() }
        if unloading {
            unloading = false
            memory?.unload()
        }
        return held.map { HeldModel(variantID: $0.variantID, modelsRoot: $0.root, bytes: Int64(memory?.residentBytes ?? 0)) }
    }

    func run(_ request: EngineRequest, progress: @Sendable (Double) -> Void) async throws -> CGImage {
        requests.append(request)
        memory?.load()
        held = (request.variant.id, request.modelDirectory)
        progress(0.5)
        switch mode {
        case let .solid(red, green, blue):
            progress(1)
            return JobRunnerTests.solid(request.width, request.height, red: red, green: green, blue: blue)
        case .waitForCancel:
            try await Task.sleep(for: .seconds(30))
            throw FakeEngineError.boom
        case let .holdUntil(gate):
            runInProgress = gate
            await gate.wait()
            runInProgress = nil
            return JobRunnerTests.solid(request.width, request.height, red: 1, green: 0, blue: 0)
        case let .fail(error):
            throw error
        }
    }
}

/// Stands in for the Core ML upscaler: returns a solid image `factor` times the source, waits until cancelled, or throws.
actor FakeUpscaleEngine: UpscaleEngine {
    private let waitForCancel: Bool
    private let failure: Error?
    /// Holds `releaseMemory()` until it opens, like a model that takes a while to free.
    private let releaseGate: Gate?
    private(set) var requests: [UpscaleRequest] = []
    private(set) var releases = 0
    /// True while `releaseMemory()` waits for its gate.
    private(set) var releasing = false

    init(waitForCancel: Bool = false, failure: Error? = nil, releaseGate: Gate? = nil) {
        self.waitForCancel = waitForCancel
        self.failure = failure
        self.releaseGate = releaseGate
    }

    func upscale(_ request: UpscaleRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage {
        requests.append(request)
        progress(0.5)
        if let failure { throw failure }
        if waitForCancel {
            try await Task.sleep(for: .seconds(30))
            throw FakeEngineError.boom
        }
        progress(1)
        let factor = request.factor.rawValue
        return JobRunnerTests.solid(request.image.width * factor, request.image.height * factor, red: 0, green: 0, blue: 1)
    }

    func releaseMemory() async {
        releases += 1
        releasing = true
        await releaseGate?.wait()
        releasing = false
    }
}

/// Opens once; waiting on it is not cancellable.
actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

enum FakeEngineError: Error, Equatable, EngineFailure {
    case boom
    /// Like `MLXEngineError.modelsMissing`: a model file went missing after the job's check.
    case modelFilesMissing

    var isModelMissing: Bool { self == .modelFilesMissing }
}

struct FakeProbe: MemoryProbe {
    var physicalMemory: UInt64
    var available: UInt64

    func availableMemory() -> UInt64 { available }
}

/// Returns free-memory values in order (the last one repeats) and counts the reads.
final class QueueProbe: MemoryProbe, @unchecked Sendable {
    let physicalMemory: UInt64
    private let lock = NSLock()
    private var values: [UInt64]
    private var storedReads = 0

    init(physicalMemory: UInt64, available: [UInt64]) {
        self.physicalMemory = physicalMemory
        values = available
    }

    var reads: Int { lock.withLock { storedReads } }

    func availableMemory() -> UInt64 {
        lock.withLock {
            storedReads += 1
            return values.count > 1 ? values.removeFirst() : values[0]
        }
    }
}

/// Runs `hook` on the first free-memory read (when the memory guard decides, after the model is selected).
final class HookProbe: MemoryProbe, @unchecked Sendable { // guarded by `lock`
    let physicalMemory: UInt64
    private let available: UInt64
    private let lock = NSLock()
    private var hook: (() -> Void)?

    init(physicalMemory: UInt64, available: UInt64, hook: @escaping () -> Void) {
        self.physicalMemory = physicalMemory
        self.available = available
        self.hook = hook
    }

    func availableMemory() -> UInt64 {
        let run = lock.withLock { () -> (() -> Void)? in
            defer { hook = nil }
            return hook
        }
        run?()
        return available
    }
}

/// Free memory that drops while the fake engine keeps a model loaded and comes back when it releases it.
final class ResidentMemory: MemoryProbe, @unchecked Sendable { // guarded by `lock`
    let physicalMemory: UInt64
    private let free: UInt64
    private let resident: UInt64
    private let lock = NSLock()
    private var loaded = false

    init(physicalMemory: UInt64, free: UInt64, resident: UInt64) {
        self.physicalMemory = physicalMemory
        self.free = free
        self.resident = resident
    }

    func availableMemory() -> UInt64 { lock.withLock { loaded ? free - resident : free } }
    func load() { lock.withLock { loaded = true } }
    func unload() { lock.withLock { loaded = false } }
    /// What the loaded model takes up; 0 when none is loaded.
    var residentBytes: UInt64 { lock.withLock { loaded ? resident : 0 } }
}

/// A `JobRunner` whose `run` returns the saved file's URL.
struct TestRunner: Sendable {
    let runner: JobRunner

    func run(_ request: JobRequest, events: @escaping @Sendable (JobEvent) -> Void) async throws -> URL {
        try await result(request, events: events).file
    }

    func result(_ request: JobRequest, events: @escaping @Sendable (JobEvent) -> Void) async throws -> JobResult {
        try await runner.run(request, events: events)
    }
}

/// Records the events of a job.
final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedEvents: [JobEvent] = []

    var events: [JobEvent] { lock.withLock { storedEvents } }

    func record(_ event: JobEvent) { lock.withLock { storedEvents.append(event) } }
}

extension JobRunnerTests {
    static let gib: UInt64 = 1 << 30
    static let variantIDs = ["flux2-klein-4b-q4", "flux2-klein-4b-q8", "flux2-klein-4b-bf16"]
}

/// A small catalog shaped like the real one, its models root, output folder and history file (shared by the job and
/// app tests).
extension XCTestCase {
    /// One small file per variant; every kind measured at every side, the peak growing with side² (bf16 the largest).
    struct Fixture {
        var catalog: ModelCatalog
        var contents: [String: Data]
        let store: ModelStore
        let output: URL
        let historyFile: URL
    }

    /// `instructExtra` is added to every instruct peak, so instruct work needs more memory than a Replace of the same side;
    /// `referenceExtra` likewise to every reference peak. `referenceSides` are the sides with a reference peak.
    /// `extendExtra` likewise to every extend peak.
    func makeFixture(peaks: Bool = true, instructExtra: Int64 = 0, referenceExtra: Int64 = 0, extendExtra: Int64 = 0,
                     referenceSides: Set<Int> = [512, 768, 1024, 1536, 2048]) throws -> Fixture {
        let root = try DownloadFixtures.temporaryRoot(self)
        var components: [ModelComponent] = []
        var variants: [ModelVariant] = []
        var contents: [String: Data] = [:]
        for (index, id) in JobRunnerTests.variantIDs.enumerated() {
            let data = DownloadFixtures.bytes(64 + index, seed: UInt8(index))
            let name = "weights-\(index).bin"
            contents[name] = data
            components.append(DownloadFixtures.component("c-\(id)", installPath: "models/\(id)",
                                                         files: [DownloadFixtures.file(name, content: data)]))
            let factor = Int64(4000 + 2000 * index)
            // Improve has no image, so its one peak is at side 0.
            let improve = PeakMemory(kind: .improve, side: 0, bytes: factor * 1000)
            let measured = peaks ? [improve] + WorkKind.allCases.filter { !$0.isSizeless }.flatMap { kind in
                [512, 768, 1024, 1536, 2048].filter { kind != .reference || referenceSides.contains($0) }.map {
                    PeakMemory(kind: kind, side: $0, bytes: Int64($0 * $0) * factor + (kind == .instruct ? instructExtra : 0)
                               + (kind == .reference ? referenceExtra : 0) + (kind == .extend ? extendExtra : 0))
                }
            } : []
            variants.append(ModelVariant(id: id, displayName: id, quantization: [.q4, .q8, .bf16][index], licence: "Apache-2.0",
                                         licenceURL: URL(string: "https://example.com/LICENSE")!, componentIDs: ["c-\(id)"],
                                         peaks: measured, defaultSteps: 4, tasks: ImageTask.flux))
        }
        return Fixture(catalog: try ModelCatalog(components: components, variants: variants), contents: contents,
                       store: ModelStore(root: root.appendingPathComponent("Models")),
                       output: root.appendingPathComponent("Output"), historyFile: root.appendingPathComponent("history.json"))
    }

    /// Installs the variant in `store` (the fixture's own by default).
    /// `unchecked`: with an earlier version's marker (the bare revision), so the files are hashed before they count.
    func install(_ id: String, in fixture: Fixture, store: ModelStore? = nil, unchecked: Bool = false) throws {
        let component = try XCTUnwrap(fixture.catalog.components.first { $0.id == "c-\(id)" })
        try DownloadFixtures.install(component, contents: component.files.map { fixture.contents[$0.path]! },
                                     in: store ?? fixture.store, marker: unchecked ? component.revision : nil)
    }
}

extension JobRunnerTests {
    func makeRunner(_ fixture: Fixture, engine: FakeEngine = FakeEngine(),
                    probe: MemoryProbe = FakeProbe(physicalMemory: 64 * gib, available: 60 * gib),
                    historyFile: URL? = nil, chosenTier: MemoryTier? = nil,
                    faces: Bool = false, upscaler: FakeUpscaleEngine = FakeUpscaleEngine(),
                    segmenter: FakeSegmentEngine = FakeSegmentEngine(),
                    inpainter: InpaintEngine = FakeInpaintEngine(),
                    objectNamer: @escaping @Sendable (CGImage, CGRect) async -> String = { _, _ in "object" },
                    provenanceKeys: ProvenanceKeyStore? = nil)
        -> (TestRunner, HistoryStore) {
        let history = HistoryStore(file: historyFile ?? fixture.historyFile)
        let runner = JobRunner(catalog: fixture.catalog, memory: probe, chosenTier: chosenTier, store: fixture.store,
                               engine: engine, upscaler: upscaler, segmenter: segmenter, inpainter: inpainter,
                               outputFolder: fixture.output, history: history, faceDetector: { _ in faces },
                               objectNamer: objectNamer, provenanceKeys: provenanceKeys)
        return (TestRunner(runner: runner), history)
    }

    static func solid(_ width: Int, _ height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
        let ctx = ImageFixtures.rgbContext(width: width, height: height)
        ctx.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    func pixel(_ image: CGImage, _ col: Int, _ row: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -col, y: -(image.height - 1 - row), width: image.width, height: image.height))
        return bytes
    }

    func outputFiles(_ fixture: Fixture) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: fixture.output.path)) ?? []
    }

    func assertJobError(_ expected: JobError, file: StaticString = #filePath, line: UInt = #line,
                        _ body: () async throws -> URL) async {
        do {
            let url = try await body()
            XCTFail("Expected \(expected), got \(url)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? JobError, expected, file: file, line: line)
        }
    }
}

/// A fixed object name for Remove, and the brushed areas it was asked about.
final class NamedAreas: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [CGRect] = []
    let answer: String

    init(answer: String) {
        self.answer = answer
    }

    var areas: [CGRect] { lock.withLock { seen } }

    var name: @Sendable (CGImage, CGRect) async -> String {
        { [self] _, brushed in
            lock.withLock { seen.append(brushed) }
            return answer
        }
    }
}
