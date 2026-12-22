import CoreGraphics
import Foundation
@testable import ImagenCore
@testable import ImagenEngineZImage
import XCTest

/// A models folder with one installed Z-Image variant whose files are three bytes each.
struct ZImageTestModels {
    let catalog: ModelCatalog
    let store: ModelStore
    let variant: ModelVariant
    let component: ModelComponent

    /// The component's folder: what the driver loads.
    var snapshot: URL { store.directory(for: component) }

    init(_ test: XCTestCase, installed: Bool = true, quantization: Quantization = .q4) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("imagen-zimage-tests-\(UUID().uuidString)", isDirectory: true)
        test.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        store = ModelStore(root: root)
        let files = ["transformer/model.safetensors", "vae/model.safetensors", "tokenizer/tokenizer.json"].map {
            ModelFile(path: $0, size: 3, sha256: String(repeating: "a", count: 64), installName: nil)
        }
        component = ModelComponent(id: "zimage", role: .transformer, repo: "test/zimage",
                                   revision: String(repeating: "b", count: 40), installPath: "test/zimage", files: files)
        let licence = try XCTUnwrap(URL(string: "https://example.invalid/licence"))
        variant = ModelVariant(id: "zimage-test", displayName: "Z-Image test", quantization: quantization, licence: "Apache-2.0",
                               licenceURL: licence, componentIDs: [component.id],
                               peaks: [PeakMemory(kind: .create, side: 1024, bytes: 1)], defaultSteps: 8, tasks: [.create],
                               engine: .zImage, adult: true)
        catalog = try ModelCatalog(components: [component], variants: [variant])
        guard installed else { return }
        for file in files {
            let url = snapshot.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("abc".utf8).write(to: url)
        }
        try store.writeVerifiedMarker(for: component)
    }

    func request(input: EngineInput = .text, width: Int = 64, height: Int = 64) -> EngineRequest {
        EngineRequest(variant: variant, modelDirectory: store.root, input: input, prompt: "a lighthouse", width: width,
                      height: height, steps: 8, seed: 7)
    }

    static func blank(_ width: Int, _ height: Int) -> CGImage? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
    }
}

enum FakeZImageError: Error, Equatable { case loadFailed }

/// Makes fake drivers and keeps them for the test to inspect.
final class FakeZImageFactory: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var drivers: [FakeZImageDriver] = []
    private let cancelAtStep: Int?
    private let failLoad: Bool

    init(cancelAtStep: Int? = nil, failLoad: Bool = false) {
        self.cancelAtStep = cancelAtStep
        self.failLoad = failLoad
    }

    var made: [FakeZImageDriver] { lock.withLock { drivers } }

    func make() -> ZImageDriving {
        let driver = FakeZImageDriver(cancelAtStep: cancelAtStep, failLoad: failLoad)
        lock.withLock { drivers.append(driver) }
        return driver
    }
}

/// Records what the host asks of it; steps check Task cancellation as the vendored core's denoise loop does.
final class FakeZImageDriver: ZImageDriving, @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private let cancelAtStep: Int?
    private let failLoad: Bool
    private var loaded: [URL] = []
    private var bits: [Int?] = []
    private var allFolders: [ZImageFolders] = []
    private var allGenerations: [ZImageGeneration] = []
    private var recorded: [String] = []
    private var unloadCount = 0
    private var steps = 0

    init(cancelAtStep: Int?, failLoad: Bool) {
        self.cancelAtStep = cancelAtStep
        self.failLoad = failLoad
    }

    var loads: [URL] { lock.withLock { loaded } }
    /// Each load's `transformerBits`.
    var loadBits: [Int?] { lock.withLock { bits } }
    var folders: [ZImageFolders] { lock.withLock { allFolders } }
    var generations: [ZImageGeneration] { lock.withLock { allGenerations } }
    var calls: [String] { lock.withLock { recorded } }
    var unloads: Int { lock.withLock { unloadCount } }
    var stepsRun: Int { lock.withLock { steps } }
    var residentBytes: Int64 { 1234 }

    func load(_ folders: ZImageFolders) async throws {
        lock.withLock {
            loaded.append(folders.snapshot.standardizedFileURL)
            bits.append(folders.transformerBits)
            allFolders.append(folders)
        }
        if failLoad { throw FakeZImageError.loadFailed }
    }

    func generate(_ generation: ZImageGeneration, onStep: @escaping @Sendable (Int, Int) -> Void) async throws -> CGImage {
        let total = generation.steps
        for step in 1 ... total {
            if Task.isCancelled { break }
            lock.withLock { steps += 1 }
            onStep(step, total)
            if step == cancelAtStep { withUnsafeCurrentTask { $0?.cancel() } }
        }
        try Task.checkCancellation()
        lock.withLock {
            recorded.append("\(generation.prompt) \(generation.width)x\(generation.height) steps \(total) seed \(generation.seed)")
            allGenerations.append(generation)
        }
        return try XCTUnwrap(ZImageTestModels.blank(generation.width, generation.height))
    }

    func unload() async {
        lock.withLock { unloadCount += 1 }
    }
}

final class ProgressValues: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var values: [Double] = []
    var all: [Double] { lock.withLock { values } }
    func append(_ value: Double) { lock.withLock { values.append(value) } }
}
