import CoreGraphics
import CoreML
import Foundation
@testable import ImagenCore
@testable import ImagenEngineCoreML
import XCTest

/// A tile model that scales by nearest neighbour; it can fail on the Neural Engine and counts what it runs.
final class FakeTileModel: TileModel, @unchecked Sendable {
    let tileSide = 256
    let scale = 4
    let units: MLComputeUnits
    let log: LoadLog

    init(units: MLComputeUnits, log: LoadLog) {
        self.units = units
        self.log = log
    }

    func upscale(_ planar: [Float]) throws -> [Float] {
        try log.enter(units)
        defer { log.leave() }
        let side = tileSide, out = side * scale
        var result = [Float](repeating: 0, count: 3 * out * out)
        for channel in 0..<3 {
            for row in 0..<out {
                let from = channel * side * side + (row / scale) * side, into = channel * out * out + row * out
                for col in 0..<out { result[into + col] = planar[from + col / scale] }
            }
        }
        return result
    }
}

/// What the fake loader and its models saw, across threads.
final class LoadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var loadedUnits: [MLComputeUnits] = []
    private var loadedURLs: [URL] = []
    private var running = 0
    private var mostAtOnce = 0
    private var tiles = 0
    var failOnNeuralEngine = false
    /// CPU loads that fail before one succeeds.
    var failingCPULoads = 0
    var tileDelay: TimeInterval = 0
    var onTile: (@Sendable (Int) -> Void)?

    var units: [MLComputeUnits] { lock.withLock { loadedUnits } }
    var urls: [URL] { lock.withLock { loadedURLs } }
    var concurrency: Int { lock.withLock { mostAtOnce } }
    var tileCount: Int { lock.withLock { tiles } }

    func loaded(_ url: URL, _ units: MLComputeUnits) throws {
        try lock.withLock {
            loadedURLs.append(url)
            loadedUnits.append(units)
            if units == .cpuOnly, failingCPULoads > 0 {
                failingCPULoads -= 1
                throw NeuralEngineFailure()
            }
        }
    }

    struct NeuralEngineFailure: Error {}

    func enter(_ units: MLComputeUnits) throws {
        let count: Int = try lock.withLock {
            if failOnNeuralEngine, units != .cpuOnly { throw NeuralEngineFailure() }
            running += 1
            mostAtOnce = max(mostAtOnce, running)
            tiles += 1
            return tiles
        }
        onTile?(count)
        if tileDelay > 0 { Thread.sleep(forTimeInterval: tileDelay) }
    }

    func leave() { lock.withLock { running -= 1 } }
}

final class CoreMLUpscaleEngineTests: XCTestCase {
    var root: URL!
    var store: ModelStore!
    var catalog: ModelCatalog!
    var variant: ModelVariant!
    var log = LoadLog()
    var compiles = 0
    var compiledOutputs = Outputs()

    final class Outputs: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [URL] = []
        var all: [URL] { lock.withLock { stored } }
        func add(_ url: URL) { lock.withLock { stored.append(url) } }
    }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("imagen-coreml-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { [root] in try? FileManager.default.removeItem(at: root!) }
        store = ModelStore(root: root)
        let inner = ModelFile(path: "Up.mlpackage/Manifest.json", size: 2, sha256: String(repeating: "c", count: 64),
                              installName: nil)
        let zip = ModelFile(path: "Up.mlpackage.zip", size: 3, sha256: String(repeating: "a", count: 64),
                            installName: nil, unpack: [inner])
        let component = ModelComponent(id: "up", role: .upscaler, repo: "test/up",
                                       revision: String(repeating: "b", count: 40), installPath: "test/up",
                                       files: [zip])
        let licence = try XCTUnwrap(URL(string: "https://example.invalid/licence"))
        variant = ModelVariant(id: "up-x4", displayName: "Up", quantization: .fp16, licence: "BSD-3-Clause",
                               licenceURL: licence, componentIDs: ["up"],
                               peaks: [PeakMemory(kind: .upscale, side: 0, bytes: 1)], defaultSteps: 1,
                               tasks: [.upscale], engine: .coreMLUpscaler)
        catalog = try ModelCatalog(components: [component], variants: [variant])
        let folder = store.directory(for: component)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Up.mlpackage"),
                                                withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: folder.appendingPathComponent("Up.mlpackage.zip"))
        try Data("{}".utf8).write(to: folder.appendingPathComponent("Up.mlpackage/Manifest.json"))
        try store.writeVerifiedMarker(for: component)
        log = LoadLog()
    }

    func engine() -> CoreMLUpscaleEngine {
        let log = log, root = root!, outputs = compiledOutputs
        return CoreMLUpscaleEngine(catalog: catalog, compile: { source in
            XCTAssertEqual(source.lastPathComponent, "Up.mlpackage")
            let output = root.appendingPathComponent("compiled-\(UUID().uuidString)/Up.mlmodelc")
            outputs.add(output)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try Data("net".utf8).write(to: output.appendingPathComponent("model.mil"))
            return output
        }, loader: { url, units in
            try log.loaded(url, units)
            return FakeTileModel(units: units, log: log)
        })
    }

    func request(_ width: Int = 300, _ height: Int = 200, factor: UpscaleFactor = .x2) -> UpscaleRequest {
        UpscaleRequest(variant: variant, modelDirectory: root, image: Self.image(width, height), factor: factor)
    }

    static func image(_ width: Int, _ height: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    func testTwoJobsLoadTheModelOnceFromTheCompiledCache() async throws {
        let engine = engine()
        let first = try await engine.upscale(request(), progress: { _ in })
        XCTAssertEqual(first.width, 600)
        XCTAssertEqual(first.height, 400)
        let second = try await engine.upscale(request(100, 80, factor: .x4), progress: { _ in })
        XCTAssertEqual(second.width, 400)
        XCTAssertEqual(second.height, 320)
        XCTAssertEqual(log.units, [.cpuAndNeuralEngine])
        let compiled = store.directory(for: catalog.components[0]).appendingPathComponent("Up.mlmodelc")
        XCTAssertEqual(log.urls.map(\.standardizedFileURL), [compiled.standardizedFileURL])
    }

    func testAFailingNeuralEngineFallsBackToTheCPUAndStaysThere() async throws {
        log.failOnNeuralEngine = true
        let engine = engine()
        let image = try await engine.upscale(request(), progress: { _ in })
        XCTAssertEqual(image.width, 600)
        XCTAssertEqual(log.units, [.cpuAndNeuralEngine, .cpuOnly])
        _ = try await engine.upscale(request(), progress: { _ in })
        XCTAssertEqual(log.units, [.cpuAndNeuralEngine, .cpuOnly])
    }

    /// A CPU load that fails leaves the model on the Neural Engine, so the next failure there tries the CPU again.
    func testAFailedCPULoadIsTriedAgainNextTime() async throws {
        log.failOnNeuralEngine = true
        log.failingCPULoads = 1
        let engine = engine()
        do {
            _ = try await engine.upscale(request(), progress: { _ in })
            XCTFail("expected the CPU load's error")
        } catch {
            XCTAssertTrue(error is LoadLog.NeuralEngineFailure, "\(error)")
        }
        _ = try await engine.upscale(request(), progress: { _ in })
        XCTAssertEqual(log.units, [.cpuAndNeuralEngine, .cpuOnly, .cpuOnly])
    }

    /// A models folder that can't be written gets the compiler's own output, kept while the model is loaded (the CPU
    /// fallback loads it again) and deleted when the model is released.
    func testAnUncachedCompileIsDeletedWithTheModel() async throws {
        let folder = store.directory(for: catalog.components[0])
        XCTAssertEqual(chmod(folder.path, 0o555), 0)
        addTeardownBlock { _ = chmod(folder.path, 0o755) }
        let engine = engine()
        _ = try await engine.upscale(request(), progress: { _ in })
        let output = try XCTUnwrap(compiledOutputs.all.first)
        XCTAssertEqual(log.urls.first?.standardizedFileURL, output.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        await engine.releaseMemory()
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testConcurrentJobsRunOneAfterTheOther() async throws {
        log.tileDelay = 0.01
        let engine = engine()
        async let first = engine.upscale(request(), progress: { _ in })
        async let second = engine.upscale(request(), progress: { _ in })
        _ = try await (first, second)
        XCTAssertEqual(log.concurrency, 1)
        XCTAssertEqual(log.units.count, 1)
    }

    func testReleasingMemoryLoadsTheModelAgainNextTime() async throws {
        let engine = engine()
        _ = try await engine.upscale(request(), progress: { _ in })
        await engine.releaseMemory()
        _ = try await engine.upscale(request(), progress: { _ in })
        XCTAssertEqual(log.units.count, 2)
    }

    func testAComponentThatIsntInstalledIsAMissingModel() async throws {
        let manifest = store.directory(for: catalog.components[0]).appendingPathComponent("Up.mlpackage/Manifest.json")
        try FileManager.default.removeItem(at: manifest)
        do {
            _ = try await engine().upscale(request(), progress: { _ in })
            XCTFail("expected a missing model")
        } catch {
            XCTAssertEqual((error as? EngineFailure)?.isModelMissing, true, "\(error)")
        }
        XCTAssertTrue(log.units.isEmpty)
    }

    func testCancellingStopsBetweenTiles() async throws {
        log.tileDelay = 0.05
        let started = expectation(description: "first tile")
        log.onTile = { if $0 == 1 { started.fulfill() } }
        let engine = engine()
        let job = Task { try await engine.upscale(self.request(600, 600), progress: { _ in }) }
        await fulfillment(of: [started], timeout: 5)
        job.cancel()
        do {
            _ = try await job.value
            XCTFail("expected a cancel")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertLessThan(log.tileCount, 9)
        // The model stays loaded.
        _ = try await engine.upscale(request(), progress: { _ in })
        XCTAssertEqual(log.units.count, 1)
    }

    func testProgressEndsAtOne() async throws {
        let values = Values()
        _ = try await engine().upscale(request(), progress: { values.add($0) })
        XCTAssertEqual(values.all.last, 1)
        XCTAssertEqual(values.all, values.all.sorted())
    }

    final class Values: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [Double] = []
        var all: [Double] { lock.withLock { stored } }
        func add(_ value: Double) { lock.withLock { stored.append(value) } }
    }

    // MARK: - Float16 arrays

    func testPlanarValuesAreReadThroughPaddedStridesAndClamped() throws {
        // 1 × 3 × 2 × 2 with each row padded to 4 values.
        let strides = [24, 8, 4, 1]
        let storage = UnsafeMutablePointer<Float16>.allocate(capacity: 72)
        storage.initialize(repeating: 9, count: 72)
        var expected: [Float] = []
        for channel in 0..<3 {
            for row in 0..<2 {
                for col in 0..<2 {
                    let value = Float(channel) * 0.25 + Float(row) * 0.1 + Float(col) * 0.05
                    storage[channel * 8 + row * 4 + col] = Float16(value)
                    expected.append(Float(Float16(value)))
                }
            }
        }
        storage[0] = -0.5
        expected[0] = 0
        storage[2 * 8 + 4 + 1] = 1.5
        expected[11] = 1
        let array = try MLMultiArray(dataPointer: storage, shape: [1, 3, 2, 2], dataType: .float16,
                                     strides: strides.map { NSNumber(value: $0) }) { $0.deallocate() }
        XCTAssertEqual(try CoreMLTileModel.planar(from: array, side: 2), expected)
    }

    func testPlanarValuesAreWrittenThroughTheArraysStrides() throws {
        let array = try MLMultiArray(shape: [1, 3, 2, 2], dataType: .float16)
        let planar: [Float] = (0..<12).map { Float($0) / 16 }
        try CoreMLTileModel.fill(array, with: planar, side: 2)
        XCTAssertEqual(try CoreMLTileModel.planar(from: array, side: 2), planar)
    }

    func testAnArrayOfTheWrongShapeIsRefused() throws {
        let array = try MLMultiArray(shape: [1, 3, 4, 4], dataType: .float16)
        XCTAssertThrowsError(try CoreMLTileModel.planar(from: array, side: 2)) {
            XCTAssertEqual($0 as? CoreMLEngineError, .unexpectedModel("output shape [1, 3, 4, 4]"))
        }
    }
}
