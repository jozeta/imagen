import CoreGraphics
import CoreML
import CoreVideo
import Foundation
@testable import ImagenCore
@testable import ImagenEngineCoreML
import XCTest

/// What the fake SAM loader and models saw, across threads.
final class SAMLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storedLoads: [SAMComputeUnits] = []
    private var storedReloads: [String] = []
    private var storedEncodes = 0
    private var storedPoints: [CGPoint] = []
    private var running = 0
    private var mostAtOnce = 0
    private var storedOrder: [String] = []
    /// The parts whose next prediction on the Neural Engine fails once.
    var failOnceOnNeuralEngine: Set<SAMPart> = []
    var delay: TimeInterval = 0
    /// Runs inside each encode (after it counts).
    var onEncode: (@Sendable () -> Void)?
    /// What every decode answers.
    var logits: [[Float]] = [SAMLog.grid { (100..<160).contains($0) && (100..<160).contains($1) }]

    /// 256² logits: +1 on the cells `isIn` picks (column, row), −1 elsewhere.
    static func grid(_ isIn: (Int, Int) -> Bool) -> [Float] {
        (0..<(256 * 256)).map { isIn($0 % 256, $0 / 256) ? 1 : -1 }
    }
    var scores: [Float] = [0.9]

    var loads: [SAMComputeUnits] { lock.withLock { storedLoads } }
    var reloads: [String] { lock.withLock { storedReloads } }
    var encodes: Int { lock.withLock { storedEncodes } }
    var points: [CGPoint] { lock.withLock { storedPoints } }
    var concurrency: Int { lock.withLock { mostAtOnce } }
    var order: [String] { lock.withLock { storedOrder } }

    func loaded(_ units: SAMComputeUnits) { lock.withLock { storedLoads.append(units) } }
    func reloaded(_ part: SAMPart, _ units: MLComputeUnits) {
        lock.withLock { storedReloads.append("\(part)@\(units == .cpuOnly ? "cpu" : "ane")") }
    }

    func run(_ part: SAMPart, units: MLComputeUnits, label: String, _ body: () -> Void = {}) throws {
        try lock.withLock {
            if units != .cpuOnly, failOnceOnNeuralEngine.contains(part) {
                failOnceOnNeuralEngine.remove(part)
                throw SAMPredictionError(part: part, underlying: SAMLog.NeuralEngineFailure())
            }
            running += 1
            mostAtOnce = max(mostAtOnce, running)
            storedOrder.append(label)
        }
        body()
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        lock.withLock { running -= 1 }
    }

    func encoded() { lock.withLock { storedEncodes += 1 } }
    func decoded(_ point: CGPoint) { lock.withLock { storedPoints.append(point) } }

    struct NeuralEngineFailure: Error {}
}

/// Stands in for the three Core ML models.
final class FakeSAMModels: SAMModels, @unchecked Sendable {
    private let log: SAMLog
    private var units: SAMComputeUnits

    init(log: SAMLog, units: SAMComputeUnits) {
        self.log = log
        self.units = units
    }

    func encode(_ pixels: CVPixelBuffer) throws -> SAMEmbedding {
        XCTAssertEqual(CVPixelBufferGetWidth(pixels), 1024)
        try log.run(.encoder, units: units.encoder, label: "encode") {
            log.encoded()
            log.onEncode?()
        }
        let array = try MLMultiArray(shape: [1], dataType: .float32)
        return SAMEmbedding(image: array, featsS0: array, featsS1: array)
    }

    func decode(_ embedding: SAMEmbedding, promptPoint: CGPoint) throws -> SAMDecoded {
        try log.run(.prompt, units: units.prompt, label: "prompt")
        try log.run(.decoder, units: units.decoder, label: "decode")
        log.decoded(promptPoint)
        return SAMDecoded(logits: log.logits, scores: log.scores)
    }

    func reload(_ part: SAMPart, units: MLComputeUnits) throws {
        log.reloaded(part, units)
        self.units[part] = units
    }
}

final class CoreMLSegmentEngineTests: XCTestCase {
    var root: URL!
    var store: ModelStore!
    var catalog: ModelCatalog!
    var variant: ModelVariant!
    var log = SAMLog()

    static let packages = ["A_ImageEncoder.mlpackage", "B_PromptEncoder.mlpackage", "C_MaskDecoder.mlpackage"]

    override func setUpWithError() throws {
        try install(Self.packages)
    }

    func install(_ packages: [String]) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("imagen-sam-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { [root] in try? FileManager.default.removeItem(at: root!) }
        store = ModelStore(root: root)
        let files = packages.map {
            ModelFile(path: "\($0)/Manifest.json", size: 2, sha256: String(repeating: "c", count: 64), installName: nil)
        }
        let component = ModelComponent(id: "sam", role: .segmenter, repo: "test/sam",
                                       revision: String(repeating: "b", count: 40), installPath: "test/sam", files: files)
        variant = ModelVariant(id: "sam-tiny", displayName: "SAM", quantization: .fp16, licence: "Apache-2.0",
                               licenceURL: try XCTUnwrap(URL(string: "https://example.invalid/licence")),
                               componentIDs: ["sam"], peaks: [PeakMemory(kind: .select, side: 0, bytes: 1)],
                               defaultSteps: 1, tasks: [.select], engine: .coreMLSegmenter)
        catalog = try ModelCatalog(components: [component], variants: [variant])
        let folder = store.directory(for: component)
        for package in packages {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(package),
                                                    withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: folder.appendingPathComponent("\(package)/Manifest.json"))
        }
        try store.writeVerifiedMarker(for: component)
        log = SAMLog()
    }

    func engine() -> CoreMLSegmentEngine {
        let log = log, root = root!
        return CoreMLSegmentEngine(catalog: catalog, compile: { source in
            let name = (source.lastPathComponent as NSString).deletingPathExtension
            let output = root.appendingPathComponent("compiled-\(UUID().uuidString)/\(name).mlmodelc")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try Data("net".utf8).write(to: output.appendingPathComponent("model.mil"))
            return output
        }, loader: { packages, units in
            XCTAssertEqual(packages.encoder.lastPathComponent, "A_ImageEncoder.mlmodelc")
            XCTAssertEqual(packages.prompt.lastPathComponent, "B_PromptEncoder.mlmodelc")
            XCTAssertEqual(packages.decoder.lastPathComponent, "C_MaskDecoder.mlmodelc")
            log.loaded(units)
            return FakeSAMModels(log: log, units: units)
        })
    }

    func image(_ key: UUID, width: Int = 300, height: Int = 200) -> SegmentImage {
        SegmentImage(variant: variant, modelDirectory: root, image: CoreMLUpscaleEngineTests.image(width, height), key: key)
    }

    func click(_ engine: CoreMLSegmentEngine, _ image: SegmentImage, _ point: CGPoint = CGPoint(x: 150, y: 100))
        async throws -> RegionMask? {
        try await engine.segment(SegmentRequest(image: image, point: point))
    }

    func testTwoClicksOnOneImageEncodeOnce() async throws {
        let engine = engine(), first = image(UUID())
        let region = try await click(engine, first)
        _ = try await click(engine, first, CGPoint(x: 10, y: 10))
        XCTAssertEqual(log.encodes, 1)
        XCTAssertEqual(log.loads, [.neuralEngine])
        XCTAssertEqual(region?.imageSize, CGSize(width: 300, height: 200))
        XCTAssertEqual(region?.point, CGPoint(x: 150, y: 100))
        XCTAssertEqual(region?.candidates.count, 1)
    }

    func testANewImageEncodesAgain() async throws {
        let engine = engine()
        _ = try await click(engine, image(UUID()))
        _ = try await click(engine, image(UUID()))
        XCTAssertEqual(log.encodes, 2)
        XCTAssertEqual(log.loads.count, 1)
    }

    func testPrepareThenClickEncodesOnce() async throws {
        let engine = engine(), opened = image(UUID())
        try await engine.prepare(opened)
        XCTAssertEqual(log.encodes, 1)
        XCTAssertEqual(log.points, [])
        _ = try await click(engine, opened)
        XCTAssertEqual(log.encodes, 1)
    }

    func testTheClickReachesSAMInTheStretchedFrame() async throws {
        let engine = engine()
        _ = try await click(engine, image(UUID(), width: 3000, height: 1000), CGPoint(x: 1500, y: 500))
        XCTAssertEqual(log.points, [CGPoint(x: 512, y: 512)])
    }

    func testNothingFoundIsNil() async throws {
        log.logits = [SAMLog.grid { _, _ in false }]
        let region = try await click(engine(), image(UUID()))
        XCTAssertNil(region)
    }

    func testAFailingDecoderFallsBackToTheCPUAloneAndStaysThere() async throws {
        log.failOnceOnNeuralEngine = [.decoder]
        let engine = engine(), opened = image(UUID())
        let region = try await click(engine, opened)
        XCTAssertNotNil(region)
        XCTAssertEqual(log.reloads, ["decoder@cpu"], "the encoder and prompt encoder stay on the Neural Engine")
        log.failOnceOnNeuralEngine = [.decoder]
        _ = try await click(engine, opened)
        XCTAssertEqual(log.reloads, ["decoder@cpu"], "already on the CPU: no Neural Engine failure to fall back from")
        XCTAssertEqual(log.loads.count, 1)
    }

    func testAFailingEncoderFallsBackAlone() async throws {
        log.failOnceOnNeuralEngine = [.encoder]
        _ = try await click(engine(), image(UUID()))
        XCTAssertEqual(log.reloads, ["encoder@cpu"])
        XCTAssertEqual(log.encodes, 1)
    }

    func testConcurrentClicksRunOneAtATimeInOrder() async throws {
        log.delay = 0.05
        let engine = engine(), opened = image(UUID())
        try await engine.prepare(opened)
        async let first = click(engine, opened, CGPoint(x: 1, y: 1))
        try await Task.sleep(for: .milliseconds(10))
        async let second = click(engine, opened, CGPoint(x: 299, y: 199))
        _ = try await (first, second)
        XCTAssertEqual(log.concurrency, 1)
        let size = CGSize(width: 300, height: 200)
        XCTAssertEqual(log.points, [SegmentGeometry.promptPoint(CGPoint(x: 1, y: 1), imageSize: size),
                                    SegmentGeometry.promptPoint(CGPoint(x: 299, y: 199), imageSize: size)])
    }

    /// Cancelled while encoding: the encoding finishes and is kept, the decode doesn't run; the next click on the image
    /// encodes nothing.
    func testACancelledClickKeepsTheModelsAndTheEncoding() async throws {
        let engine = engine(), opened = image(UUID())
        let started = DispatchSemaphore(value: 0), proceed = DispatchSemaphore(value: 0)
        log.onEncode = {
            started.signal()
            proceed.wait()
        }
        let task = Task { try await self.click(engine, opened) }
        await Task.detached { started.wait() }.value
        task.cancel()
        proceed.signal()
        do {
            _ = try await task.value
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertEqual(log.points, [], "no decode")
        log.onEncode = nil
        _ = try await click(engine, opened)
        XCTAssertEqual(log.encodes, 1)
        XCTAssertEqual(log.loads.count, 1)
    }

    func testReleasingMemoryLoadsAndEncodesAgain() async throws {
        let engine = engine(), opened = image(UUID())
        _ = try await click(engine, opened)
        await engine.releaseMemory()
        _ = try await click(engine, opened)
        XCTAssertEqual(log.loads.count, 2)
        XCTAssertEqual(log.encodes, 2)
    }

    func testAModelThatIsntInstalledIsMissing() async throws {
        try FileManager.default.removeItem(at: store.directory(for: catalog.components[0])
            .appendingPathComponent("C_MaskDecoder.mlpackage/Manifest.json"))
        do {
            _ = try await click(engine(), image(UUID()))
            XCTFail("expected modelMissing")
        } catch {
            XCTAssertTrue((error as? EngineFailure)?.isModelMissing == true, "\(error)")
        }
        XCTAssertEqual(log.loads.count, 0)
    }

    func testAComponentWithoutAMaskDecoderIsUnexpected() async throws {
        try install(["A_ImageEncoder.mlpackage", "B_PromptEncoder.mlpackage", "C_Other.mlpackage"])
        do {
            _ = try await click(engine(), image(UUID()))
            XCTFail("expected unexpectedModel")
        } catch {
            guard case .unexpectedModel = error as? CoreMLEngineError else { return XCTFail("\(error)") }
        }
        try install(["A_ImageEncoder.mlpackage", "B_PromptEncoder.mlpackage", "C_MaskDecoder.mlpackage",
                     "D_MaskDecoder.mlpackage"])
        do {
            _ = try await click(engine(), image(UUID()))
            XCTFail("expected unexpectedModel: two decoders")
        } catch {
            guard case .unexpectedModel = error as? CoreMLEngineError else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(log.loads.count, 0)
    }

    func testEachPackageIsCompiledAndCachedBesideIt() async throws {
        _ = try await click(engine(), image(UUID()))
        let folder = store.directory(for: catalog.components[0])
        for name in ["A_ImageEncoder", "B_PromptEncoder", "C_MaskDecoder"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(name).mlmodelc").path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".imagen-compiled-\(name)").path))
        }
    }
}
