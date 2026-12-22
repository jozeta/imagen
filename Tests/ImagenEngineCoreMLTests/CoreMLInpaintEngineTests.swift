import CoreGraphics
import CoreML
import XCTest
@testable import ImagenCore
@testable import ImagenEngineCoreML

/// A fill model that records what it was given and answers with solid red (or fails on the Neural Engine).
final class FakeFillModel: FillModel, @unchecked Sendable {
    let side: Int
    private let units: MLComputeUnits
    private let log: FillLog

    init(side: Int, units: MLComputeUnits, log: FillLog) {
        self.side = side
        self.units = units
        self.log = log
    }

    func fill(image: CGImage, mask: [UInt8]) throws -> CGImage {
        try log.ran(units, image: image, mask: mask)
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()!
    }
}

final class FillLog: @unchecked Sendable {
    private let lock = NSLock()
    private var loadedUnits: [MLComputeUnits] = []
    private var sizes: [CGSize] = []
    private var masks: [[UInt8]] = []
    var failOnNeuralEngine = false
    struct NeuralEngineFailure: Error {}

    var units: [MLComputeUnits] { lock.withLock { loadedUnits } }
    var imageSizes: [CGSize] { lock.withLock { sizes } }
    var maskBytes: [[UInt8]] { lock.withLock { masks } }

    func loaded(_ units: MLComputeUnits) { lock.withLock { loadedUnits.append(units) } }

    func ran(_ units: MLComputeUnits, image: CGImage, mask: [UInt8]) throws {
        try lock.withLock {
            if failOnNeuralEngine, units != .cpuOnly { throw NeuralEngineFailure() }
            sizes.append(CGSize(width: image.width, height: image.height))
            masks.append(mask)
        }
    }
}

final class CoreMLInpaintEngineTests: XCTestCase {
    var root: URL!
    var store: ModelStore!
    var catalog: ModelCatalog!
    var variant: ModelVariant!
    var log = FillLog()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("imagen-inpaint-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { [root] in try? FileManager.default.removeItem(at: root!) }
        store = ModelStore(root: root)
        let file = ModelFile(path: "Fill.mlpackage/Manifest.json", size: 2, sha256: String(repeating: "c", count: 64),
                             installName: nil)
        let component = ModelComponent(id: "fill", role: .inpainter, repo: "test/fill",
                                       revision: String(repeating: "b", count: 40), installPath: "test/fill",
                                       files: [file])
        let licence = try XCTUnwrap(URL(string: "https://example.invalid/licence"))
        variant = ModelVariant(id: "fill", displayName: "Fill", quantization: .fp32, licence: "Apache-2.0",
                               licenceURL: licence, componentIDs: ["fill"],
                               peaks: [PeakMemory(kind: .erase, side: 0, bytes: 1)], defaultSteps: 1,
                               tasks: [.remove], engine: .coreMLInpainter)
        catalog = try ModelCatalog(components: [component], variants: [variant])
        let folder = store.directory(for: component)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Fill.mlpackage"),
                                                withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("Fill.mlpackage/Manifest.json"))
        try store.writeVerifiedMarker(for: component)
        log = FillLog()
    }

    func engine() -> CoreMLInpaintEngine {
        let log = log, root = root!
        return CoreMLInpaintEngine(catalog: catalog, compile: { source in
            XCTAssertEqual(source.lastPathComponent, "Fill.mlpackage")
            let output = root.appendingPathComponent("compiled-\(UUID().uuidString)/Fill.mlmodelc")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try Data("net".utf8).write(to: output.appendingPathComponent("model.mil"))
            return output
        }, loader: { _, units in
            log.loaded(units)
            return FakeFillModel(side: 64, units: units, log: log)
        })
    }

    static func image(_ width: Int, _ height: Int, grey: Bool = false, value: CGFloat = 1) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: grey ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: grey ? CGImageAlphaInfo.none.rawValue
                                    : CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0, green: value, blue: 0, alpha: 1)
        if grey { context.setFillColor(gray: value, alpha: 1) }
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    func request(mask: CGImage? = nil) -> InpaintRequest {
        InpaintRequest(variant: variant, modelDirectory: root, image: Self.image(300, 200),
                       mask: mask ?? Self.image(300, 200, grey: true, value: 0.3))
    }

    func testTheCropIsFilledAtTheModelsSideAndScaledBack() async throws {
        let result = try await engine().inpaint(request())
        XCTAssertEqual(result.width, 300)
        XCTAssertEqual(result.height, 200)
        XCTAssertEqual(log.imageSizes, [CGSize(width: 64, height: 64)])
        let mask = try XCTUnwrap(log.maskBytes.first)
        XCTAssertEqual(mask.count, 64 * 64)
        XCTAssertEqual(Set(mask), [255], "any part of the mask is filled (binary, as LaMa expects)")
    }

    func testTheModelLoadsOnceForTwoFills() async throws {
        let engine = engine()
        _ = try await engine.inpaint(request())
        _ = try await engine.inpaint(request())
        XCTAssertEqual(log.units, [.all])
    }

    func testAFailingNeuralEngineFallsBackToTheCPU() async throws {
        log.failOnNeuralEngine = true
        let result = try await engine().inpaint(request())
        XCTAssertEqual(result.width, 300)
        XCTAssertEqual(log.units, [.all, .cpuOnly])
    }

    func testReleasingMemoryLoadsTheModelAgainNextTime() async throws {
        let engine = engine()
        _ = try await engine.inpaint(request())
        await engine.releaseMemory()
        _ = try await engine.inpaint(request())
        XCTAssertEqual(log.units, [.all, .all])
    }

    func testAComponentThatIsntInstalledIsAMissingModel() async throws {
        try FileManager.default.removeItem(at: root)
        do {
            _ = try await engine().inpaint(request())
            XCTFail("expected a missing model")
        } catch let error as CoreMLEngineError {
            XCTAssertTrue(error.isModelMissing)
        }
    }

    func testAMaskOfAnotherSizeIsRefused() async throws {
        do {
            _ = try await engine().inpaint(request(mask: Self.image(10, 10, grey: true)))
            XCTFail("expected a refusal")
        } catch CoreMLEngineError.unexpectedModel {}
    }
}
