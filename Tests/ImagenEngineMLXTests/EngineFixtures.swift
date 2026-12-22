import CoreGraphics
import Foundation
@testable import ImagenCore
import XCTest
@testable import ImagenEngineMLX

enum FakePipelineError: Error, Equatable {
    case boom
}

/// Thread-safe list of values seen from callbacks.
final class Values: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var values: [Double] = []

    var all: [Double] { lock.withLock { values } }
    func append(_ value: Double) { lock.withLock { values.append(value) } }
}

/// Makes `FakePipeline`s and records what it was asked for.
final class FakeFactory: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var storedMade: [PipelineSetup] = []
    private var storedPipelines: [FakePipeline] = []
    private var storedFailure: Error?
    let stepDelay: Duration
    /// Closed: every run waits in its "loading" phase (before step 1) until the test opens it.
    let loading = Gate()
    let outputSize: (Int, Int)?
    let activity = Activity()
    /// What a fake Improve streams, chunk by chunk, as the package's `chatQwen3` does (raw, thinking tags included).
    let improveChunks: [String]

    init(loadingOpen: Bool = true, stepDelay: Duration = .zero, outputSize: (Int, Int)? = nil,
         failure: Error? = nil,
         improveChunks: [String] = ["<think>\n\n</think>\n\n", "A black dog ", "in a sunlit park."]) {
        if loadingOpen { loading.open() }
        self.stepDelay = stepDelay
        self.outputSize = outputSize
        self.improveChunks = improveChunks
        storedFailure = failure
    }

    var made: [PipelineSetup] { lock.withLock { storedMade } }
    var pipelines: [FakePipeline] { lock.withLock { storedPipelines } }
    var maxConcurrent: Int { activity.maxConcurrent }
    var failure: Error? {
        get { lock.withLock { storedFailure } }
        set { lock.withLock { storedFailure = newValue } }
    }

    func make(_ setup: PipelineSetup) throws -> PipelineDriving {
        let pipeline = FakePipeline(factory: self)
        lock.withLock {
            storedMade.append(setup)
            storedPipelines.append(pipeline)
        }
        return pipeline
    }

    func waitUntilGenerating() async throws {
        for _ in 0 ..< 500 {
            if activity.current > 0 { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("the fake pipeline never started")
    }
}

/// Counts runs in progress.
final class Activity: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var running = 0
    private var peak = 0

    var current: Int { lock.withLock { running } }
    var maxConcurrent: Int { lock.withLock { peak } }

    func begin() { lock.withLock { running += 1; peak = max(peak, running) } }
    func end() { lock.withLock { running -= 1 } }
}

/// Stands in for the package's pipeline: a "loading" phase (`FakeFactory.loading`), then one progress call per step,
/// then a solid image of the requested size. On a requested cancel it does what `PackagePipeline` makes the package do:
/// unload inside the step callback (except after the last step) and throw at the next step.
final class FakePipeline: PipelineDriving, @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private let factory: FakeFactory
    private var storedCalls: [String] = []
    private var storedUnloads = 0
    private var storedMask: CGImage?
    private var storedCompletedSteps = 0
    private var storedReferences: (sizes: [String], maxPixels: Int)?
    private var storedExtend: ExtendCall?
    private var storedImprovements: [Improvement] = []
    private var storedTextModelUnloads = 0
    private var storedChunksSent = 0

    /// What the fake's loaded models hold.
    let residentBytes: Int64 = 1 << 30

    init(factory: FakeFactory) {
        self.factory = factory
    }

    var calls: [String] { lock.withLock { storedCalls } }
    var unloads: Int { lock.withLock { storedUnloads } }
    var lastMask: CGImage? { lock.withLock { storedMask } }
    /// Steps of all runs that ran to their progress call.
    var completedSteps: Int { lock.withLock { storedCompletedSteps } }
    /// The last reference run's image sizes (`WxH`, in order) and pixel ceiling.
    var lastReferences: (sizes: [String], maxPixels: Int)? { lock.withLock { storedReferences } }
    var improvements: [Improvement] { lock.withLock { storedImprovements } }
    /// The last extend run's canvas, mask and reference, as the pipeline got them.
    var lastExtend: ExtendCall? { lock.withLock { storedExtend } }
    var textModelUnloads: Int { lock.withLock { storedTextModelUnloads } }
    /// Improve chunks handed to the callback before it said stop (or all of them).
    var chunksSent: Int { lock.withLock { storedChunksSent } }

    func textToImage(_ generation: Generation, progress: @escaping StepProgress) async throws -> CGImage {
        try await generate("text", generation, progress)
    }

    func inpaint(_ generation: Generation, image: CGImage, mask: CGImage,
                 progress: @escaping StepProgress) async throws -> CGImage {
        lock.withLock { storedMask = mask }
        return try await generate("inpaint", generation, progress)
    }

    func instruct(_ generation: Generation, image: CGImage, progress: @escaping StepProgress) async throws -> CGImage {
        try await generate("instruct", generation, progress)
    }

    func reference(_ generation: Generation, images: [CGImage], maxReferencePixels: Int,
                   progress: @escaping StepProgress) async throws -> CGImage {
        lock.withLock { storedReferences = (images.map { "\($0.width)x\($0.height)" }, maxReferencePixels) }
        return try await generate("reference", generation, progress)
    }

    func extend(_ generation: Generation, canvas: CGImage, mask: CGImage, reference: CGImage,
                progress: @escaping StepProgress) async throws -> CGImage {
        lock.withLock { storedExtend = ExtendCall(canvas: canvas, mask: mask, reference: reference) }
        return try await generate("extend", generation, progress)
    }

    /// Like the package: waits in "loading" (`FakeFactory.loading`), then hands chunks to `onChunk` until it returns
    /// false, and returns the whole raw text generated so far.
    func improve(_ improvement: Improvement, onChunk: @escaping @Sendable (String) -> Bool) async throws -> String {
        factory.activity.begin()
        defer { factory.activity.end() }
        lock.withLock { storedImprovements.append(improvement) }
        if let failure = factory.failure { throw failure }
        await factory.loading.wait()
        var text = ""
        for chunk in factory.improveChunks {
            if factory.stepDelay > .zero { try? await Task.sleep(for: factory.stepDelay) }
            text += chunk
            lock.withLock { storedChunksSent += 1 }
            if !onChunk(chunk) { break }
        }
        return text
    }

    func unloadTextModel() async {
        lock.withLock { storedTextModelUnloads += 1 }
    }

    func unload() async {
        lock.withLock { storedUnloads += 1 }
    }

    private func generate(_ kind: String, _ generation: Generation, _ progress: StepProgress) async throws -> CGImage {
        let (width, height, steps) = (generation.width, generation.height, generation.steps)
        factory.activity.begin()
        defer { factory.activity.end() }
        lock.withLock { storedCalls.append("\(kind) \(width)x\(height) steps \(steps) seed \(generation.seed)") }
        if let failure = factory.failure { throw failure }
        await factory.loading.wait()
        for step in 1 ... steps {
            if factory.stepDelay > .zero { try? await Task.sleep(for: factory.stepDelay) }
            progress(step, steps)
            lock.withLock { storedCompletedSteps += 1 }
            if generation.cancel.shouldUnload(afterStep: step, of: steps) {
                await unload()
                throw FakePipelineError.boom // the package's generationCancelled is not CancellationError
            }
        }
        let size = factory.outputSize ?? (width, height)
        return TestImages.solid(size.0, size.1)
    }
}

/// What one extend run got.
struct ExtendCall {
    let canvas: CGImage
    let mask: CGImage
    let reference: CGImage
}

/// A one-shot latch: `wait()` suspends until `open()`.
final class Gate: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func open() {
        let resumed = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            isOpen = true
            defer { waiters = [] }
            return waiters
        }
        resumed.forEach { $0.resume() }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let ready = lock.withLock { () -> Bool in
                if !isOpen { waiters.append(continuation) }
                return isOpen
            }
            if ready { continuation.resume() }
        }
    }
}

/// Holds the job a callback cancels.
final class JobBox: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var job: Task<CGImage, Error>?

    func set(_ task: Task<CGImage, Error>) { lock.withLock { job = task } }
    func cancel() { lock.withLock { job }?.cancel() }
}

/// A temporary models root with a two-variant catalog whose files are (optionally) installed.
struct EngineTestModels {
    let catalog: ModelCatalog
    let store: ModelStore
    let variant: ModelVariant
    let otherVariant: ModelVariant
    let textEncoder: ModelComponent

    init(_ test: XCTestCase, installed: Bool = true) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("imagen-engine-tests-\(UUID().uuidString)", isDirectory: true)
        test.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        store = ModelStore(root: root)

        func component(_ id: String, _ role: ComponentRole) -> ModelComponent {
            let file = ModelFile(path: "weights.bin", size: 3, sha256: String(repeating: "a", count: 64), installName: nil)
            return ModelComponent(id: id, role: role, repo: "test/\(id)", revision: String(repeating: "b", count: 40),
                                  installPath: "test/\(id)", files: [file])
        }
        let transformer = component("transformer", .transformer)
        let encoder = component("text-encoder", .textEncoder)
        textEncoder = encoder
        let licence = try XCTUnwrap(URL(string: "https://example.invalid/licence"))
        func makeVariant(_ id: String, _ quantization: Quantization) -> ModelVariant {
            ModelVariant(id: id, displayName: id, quantization: quantization, licence: "Apache-2.0", licenceURL: licence,
                         componentIDs: [transformer.id, encoder.id], peaks: [PeakMemory(kind: .create, side: 1024, bytes: 1)],
                         defaultSteps: 4, tasks: [.create, .replace, .remove, .instruct])
        }
        let variant = makeVariant("test-q8", .q8)
        let otherVariant = makeVariant("test-bf16", .bf16)
        self.variant = variant
        self.otherVariant = otherVariant
        catalog = try ModelCatalog(components: [transformer, textEncoder], variants: [variant, otherVariant])

        guard installed else { return }
        for component in [transformer, encoder] {
            let directory = store.directory(for: component)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("abc".utf8).write(to: directory.appendingPathComponent("weights.bin"))
            // As a download leaves it: a marker with each file's verified size and date.
            try store.writeVerifiedMarker(for: component)
        }
    }

    func request(_ input: EngineInput, variant: ModelVariant? = nil, width: Int = 64, height: Int = 64) -> EngineRequest {
        EngineRequest(variant: variant ?? self.variant, modelDirectory: store.root, input: input, prompt: "a boat",
                      width: width, height: height, steps: 4, seed: 7)
    }

    func improveRequest(variant: ModelVariant? = nil) -> ImproveRequest {
        ImproveRequest(variant: variant ?? self.variant, modelDirectory: store.root, systemPrompt: "Rewrite it.",
                       prompt: "a black dog", maxTokens: 200, seed: 9)
    }
}

enum TestImages {
    static func solid(_ width: Int, _ height: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        ctx?.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx?.makeImage() else { preconditionFailure("could not draw a test image") }
        return image
    }

    /// A grey mask of side × side, white inside a square `inset` pixels from each edge.
    static func square(_ side: Int, inset: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        ctx?.setFillColor(gray: 0, alpha: 1)
        ctx?.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx?.setFillColor(gray: 1, alpha: 1)
        ctx?.fill(CGRect(x: inset, y: inset, width: side - 2 * inset, height: side - 2 * inset))
        guard let image = ctx?.makeImage() else { preconditionFailure("could not draw a test mask") }
        return image
    }

    /// A white grey mask of width × height.
    static func whiteMask(_ width: Int, _ height: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        ctx?.setFillColor(gray: 1, alpha: 1)
        ctx?.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx?.makeImage() else { preconditionFailure("could not draw a test mask") }
        return image
    }

    /// The grey value (0–255) at (x, y), top-left origin.
    static func grey(_ image: CGImage, x column: Int, y row: Int) -> Double {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let ctx = CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
                            bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                            bitmapInfo: CGImageAlphaInfo.none.rawValue)
        ctx?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Double(pixels[row * image.width + column])
    }
}

/// The FLUX GPU tests never click.
struct NoSegmentEngine: SegmentEngine {
    func prepare(_ image: SegmentImage) async throws { XCTFail("the segmenter ran in a FLUX test") }
    func segment(_ request: SegmentRequest) async throws -> RegionMask? {
        XCTFail("the segmenter ran in a FLUX test")
        return nil
    }
    func releaseMemory() async {}
    func waitUntilIdle() async {}
}
