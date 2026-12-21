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
    private var storedWaitForUnload: Bool
    let stepDelay: Duration
    let outputSize: (Int, Int)?
    let activity = Activity()

    init(waitForUnload: Bool = false, stepDelay: Duration = .zero, outputSize: (Int, Int)? = nil,
         failure: Error? = nil) {
        storedWaitForUnload = waitForUnload
        self.stepDelay = stepDelay
        self.outputSize = outputSize
        storedFailure = failure
    }

    var made: [PipelineSetup] { lock.withLock { storedMade } }
    var pipelines: [FakePipeline] { lock.withLock { storedPipelines } }
    var maxConcurrent: Int { activity.maxConcurrent }
    var failure: Error? {
        get { lock.withLock { storedFailure } }
        set { lock.withLock { storedFailure = newValue } }
    }
    var waitForUnload: Bool {
        get { lock.withLock { storedWaitForUnload } }
        set { lock.withLock { storedWaitForUnload = newValue } }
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

/// Stands in for the package's pipeline: four steps, then a solid image of the requested size. With `waitForUnload`
/// it behaves like the package after `clearAll()`: the loop throws at its next step.
final class FakePipeline: PipelineDriving, @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private let factory: FakeFactory
    private var storedCalls: [String] = []
    private var storedUnloads = 0
    private var storedMask: CGImage?

    init(factory: FakeFactory) {
        self.factory = factory
    }

    var calls: [String] { lock.withLock { storedCalls } }
    var unloads: Int { lock.withLock { storedUnloads } }
    var lastMask: CGImage? { lock.withLock { storedMask } }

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

    func unload() async {
        lock.withLock { storedUnloads += 1 }
    }

    private func generate(_ kind: String, _ generation: Generation, _ progress: StepProgress) async throws -> CGImage {
        let (width, height, steps) = (generation.width, generation.height, generation.steps)
        factory.activity.begin()
        defer { factory.activity.end() }
        lock.withLock { storedCalls.append("\(kind) \(width)x\(height) steps \(steps) seed \(generation.seed)") }
        if let failure = factory.failure { throw failure }
        if factory.waitForUnload {
            while unloads == 0 { try? await Task.sleep(for: .milliseconds(5)) }
            throw FakePipelineError.boom // what the package throws after clearAll() is not CancellationError
        }
        for step in 1 ... steps {
            if factory.stepDelay > .zero { try? await Task.sleep(for: factory.stepDelay) }
            progress(step, steps)
        }
        let size = factory.outputSize ?? (width, height)
        return TestImages.solid(size.0, size.1)
    }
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
            try Data(component.revision.utf8).write(to: directory.appendingPathComponent(ModelStore.markerName))
        }
    }

    func request(_ input: EngineInput, variant: ModelVariant? = nil, width: Int = 64, height: Int = 64) -> EngineRequest {
        EngineRequest(variant: variant ?? self.variant, modelDirectory: store.root, input: input, prompt: "a boat",
                      width: width, height: height, steps: 4, seed: 7)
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
