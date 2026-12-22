import CoreGraphics
import Darwin
import Foundation
import XCTest
@testable import ImagenCore
@testable import ImagenEngineMLX

/// Measures FLUX.2 Klein 9B's peak memory for one catalog cell (kind × side) per process, as the engine spike measured
/// Klein 4B, so the catalog's provisional 9B peaks can be replaced by measured ones. Opt-in, needs the 9B model installed,
/// downloads nothing. `scripts/measure-9b-peaks.sh` runs every cell, one process each, and prints
/// the catalog's `peaks` array; one cell by hand:
///
///     IMAGEN_MLX_TESTS=1 IMAGEN_PEAK_VARIANT=flux2-klein-9b-q8 IMAGEN_PEAK_KIND=create IMAGEN_PEAK_SIDE=1024 \
///       swift test --filter Klein9BPeakTests/testMeasureOneCell
///
/// The recipes are the spike's: 4 steps, guidance 1.0, square sides, straight through `MLXImageEngine` (no memory guard,
/// which would step the provisional peaks down). Create: the lighthouse prompt, seed 42. Replace: a centred square mask
/// of 300/1024 of the side on a test picture. Edit: the descriptive night prompt. Reference: three references at
/// ≤ 0.5 MP. Extend: the worst layout, an (L − 64)² source centred on an L × L canvas. Improve: the Standard system
/// prompt on "a black dog". `IMAGEN_CHECK_SOURCE` replaces the drawn test picture with a photo.
///
/// The peak is the process's peak physical footprint (`/usr/bin/time -l`'s "peak memory footprint"). A watchdog ends
/// the process (exit 3, a `PEAK-ABORT` line) when the footprint passes `IMAGEN_PEAK_LIMIT_GB` (default 82 % of this
/// Mac's memory, the spike's 52 of 64 GiB) or the run passes `IMAGEN_PEAK_TIMEOUT` seconds (default 600).
final class Klein9BPeakTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    private var modelsRoot: URL {
        environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? ModelStore.defaultRoot
    }

    /// The 9B variant to measure, installed in the models folder; skips otherwise.
    private func installedVariant() async throws -> ModelVariant {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
        let id = try XCTUnwrap(environment["IMAGEN_PEAK_VARIANT"], "set IMAGEN_PEAK_VARIANT")
        let variant = try XCTUnwrap(ModelCatalog.bundled.variant(id: id), "\(id) is not in the catalog")
        XCTAssertEqual(variant.family, .klein9B, "this test measures Klein 9B")
        let store = ModelStore(root: modelsRoot)
        try XCTSkipUnless(store.isPresent(variant, in: .bundled), "\(id) is not installed in \(modelsRoot.path)")
        // As the app does at launch: files without a verified stamp are hashed once.
        _ = try await ModelCheck.run(store.uncheckedComponents(in: .bundled), in: store) { _ in }
        try XCTSkipUnless(store.isInstalled(variant, in: .bundled), "\(id) didn't pass its SHA-256 check")
        return variant
    }

    /// Prints `CELL <kind> <side>` for every peak the catalog lists for the variant (the script's work list).
    func testListCells() async throws {
        let variant = try await installedVariant()
        for peak in variant.peaks { print("CELL \(peak.kind.rawValue) \(peak.side)") }
    }

    func testMeasureOneCell() async throws {
        let variant = try await installedVariant()
        let kind = try XCTUnwrap(environment["IMAGEN_PEAK_KIND"].flatMap(WorkKind.init(rawValue:)), "set IMAGEN_PEAK_KIND")
        let side = try XCTUnwrap(environment["IMAGEN_PEAK_SIDE"].flatMap(Int.init), "set IMAGEN_PEAK_SIDE")
        XCTAssertEqual(side == 0, kind == .improve, "Improve is side 0, every other kind a square side")
        let watchdog = Watchdog(limitBytes: limitBytes, timeout: environment["IMAGEN_PEAK_TIMEOUT"].flatMap(Double.init) ?? 600,
                                cell: "\(variant.id) \(kind.rawValue) \(side)")
        watchdog.start()
        let engine = MLXImageEngine()
        let started = Date()

        if kind == .improve {
            let request = ImproveRequest(variant: variant, modelDirectory: modelsRoot,
                                         systemPrompt: PromptImprovement.systemPrompt(for: .standard), prompt: "a black dog",
                                         maxTokens: PromptImprovement.maxTokens, seed: 9)
            let text = try await engine.improve(request) { _ in true }
            XCTAssertFalse(text.isEmpty)
        } else {
            let request = try self.request(variant, kind: kind, side: side)
            let image = try await engine.run(request) { _ in }
            XCTAssertEqual(image.width, side)
            if let output = environment["IMAGEN_CHECK_OUTPUT"] {
                let url = URL(fileURLWithPath: output, isDirectory: true)
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                try ImageExporter.writePNG(image, to: url.appendingPathComponent("9b-\(variant.id)-\(kind.rawValue)-\(side).png"))
            }
        }
        let seconds = Date().timeIntervalSince(started)
        await engine.releaseMemory()
        watchdog.stop()
        print(String(format: "PEAK {\"kind\": \"%@\", \"side\": %d, \"bytes\": %lld} variant %@, %.1f s, %.2f GB",
                     kind.rawValue, side, Footprint.peak, variant.id, seconds, Double(Footprint.peak) / 1e9))
    }

    /// The requests are what the engine accepts (sizes, reference count), checked without a GPU or a model.
    func testEveryCellsRequestIsWellFormed() throws {
        let variant = try XCTUnwrap(ModelCatalog.bundled.variant(id: "flux2-klein-9b-q8"))
        for peak in variant.peaks where peak.kind != .improve {
            let request = try request(variant, kind: peak.kind, side: peak.side)
            XCTAssertEqual([request.width, request.height, request.steps], [peak.side, peak.side, 4])
            switch request.input {
            case .text: XCTAssertEqual(peak.kind, .create)
            case let .inpaint(image, mask), let .extend(image, mask, _):
                XCTAssertEqual([image.width, image.height, mask.width, mask.height], Array(repeating: peak.side, count: 4))
            case let .instruct(image): XCTAssertEqual([image.width, image.height], [peak.side, peak.side])
            case let .reference(images):
                XCTAssertEqual(images.count, 3)
                XCTAssertTrue(images.allSatisfy { $0.width * $0.height <= ReferenceScaling.maxPixels })
            }
        }
    }

    private var limitBytes: Int64 {
        if let gigabytes = environment["IMAGEN_PEAK_LIMIT_GB"].flatMap(Double.init) { return Int64(gigabytes * 1e9) }
        return Int64(Double(ProcessInfo.processInfo.physicalMemory) * 0.82)
    }

    private func request(_ variant: ModelVariant, kind: WorkKind, side: Int) throws -> EngineRequest {
        let lighthouse = "a lighthouse on a rocky coast at dusk, detailed, photograph"
        let input: EngineInput
        var prompt = lighthouse
        switch kind {
        case .improve, .upscale, .select, .erase:
            preconditionFailure("\(kind) runs without a FLUX image request")
        case .create:
            input = .text
        case .replace:
            let inset = (side - side * 300 / 1024) / 2
            input = .inpaint(image: try source(side), mask: try Self.mask(side: side, keep: inset))
            prompt = "a lighthouse on a rocky coast at dusk, a small wooden boat floating on the sea in the centre of the "
                + "picture, detailed, photograph"
        case .instruct:
            input = .instruct(image: try source(side))
            prompt = "Turn this photo into a night scene: dark night sky, the coast lit only by the lighthouse and "
                + "moonlight, same rocks and sea"
        case .reference:
            let reference = ReferenceScaling.scaled(try source(1024))
            input = .reference(images: [reference, reference, reference])
            prompt = "the lighthouse from image 1 on a sunny morning"
        case .extend:
            let pass = ExtendPass(canvas: CGSize(width: side, height: side),
                                  sourceRect: CGRect(x: 32, y: 32, width: side - 64, height: side - 64),
                                  growing: [.top, .bottom, .left, .right])
            let picture = try source(side - 64)
            input = .extend(canvas: try XCTUnwrap(ExtendCanvas.canvas(for: pass, source: picture, seed: 1)),
                            mask: try XCTUnwrap(ExtendCanvas.mask(for: pass, ramp: ExtendGeometry.rampWidth)),
                            reference: picture)
        }
        return EngineRequest(variant: variant, modelDirectory: modelsRoot, input: input, prompt: prompt, width: side,
                             height: side, steps: variant.defaultSteps, seed: 42)
    }

    /// `IMAGEN_CHECK_SOURCE` scaled to `side`², or a drawn picture (sky, sea, a tower) when it isn't set.
    private func source(_ side: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let size = CGFloat(side)
        if let path = environment["IMAGEN_CHECK_SOURCE"] {
            context.draw(try ImageLoader.load(URL(fileURLWithPath: path)), in: CGRect(x: 0, y: 0, width: size, height: size))
        } else {
            context.setFillColor(red: 0.2, green: 0.35, blue: 0.6, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size * 0.45))
            context.setFillColor(red: 0.95, green: 0.6, blue: 0.4, alpha: 1)
            context.fill(CGRect(x: 0, y: size * 0.45, width: size, height: size * 0.55))
            context.setFillColor(red: 0.9, green: 0.9, blue: 0.88, alpha: 1)
            context.fill(CGRect(x: size * 0.6, y: size * 0.3, width: size * 0.08, height: size * 0.4))
        }
        return try XCTUnwrap(context.makeImage())
    }

    /// White (repaint) in the centred square `keep` px in from each edge, black elsewhere.
    private static func mask(side: Int, keep: Int) throws -> CGImage {
        let context = try XCTUnwrap(Mask.greyContext(width: side, height: side, data: nil))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: keep, y: keep, width: side - 2 * keep, height: side - 2 * keep))
        return try XCTUnwrap(context.makeImage())
    }
}

/// This process's physical footprint, now and at its peak (`task_vm_info`).
private enum Footprint {
    private static var info: task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info : nil
    }

    static var current: Int64 { info.map { Int64($0.phys_footprint) } ?? -1 }
    static var peak: Int64 { info.map { Int64($0.ledger_phys_footprint_peak) } ?? -1 }
}

/// Ends the process when the footprint or the time passes its limit, so a cell that doesn't fit can't swap the Mac to a
/// crawl (the spike's guard).
private final class Watchdog: @unchecked Sendable { // `stopped` guarded by `lock`
    private let limitBytes: Int64
    private let timeout: TimeInterval
    private let cell: String
    private let lock = NSLock()
    private var stopped = false

    init(limitBytes: Int64, timeout: TimeInterval, cell: String) {
        self.limitBytes = limitBytes
        self.timeout = timeout
        self.cell = cell
    }

    func start() {
        let started = Date()
        Thread.detachNewThread { [self] in
            while !lock.withLock({ stopped }) {
                let footprint = Footprint.current
                let seconds = Date().timeIntervalSince(started)
                if footprint > limitBytes || seconds > timeout {
                    print(String(format: "PEAK-ABORT %@: footprint %.2f GB (limit %.2f GB), %.0f s (limit %.0f s)",
                                 cell, Double(footprint) / 1e9, Double(limitBytes) / 1e9, seconds, timeout))
                    fflush(stdout)
                    exit(3)
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
        }
    }

    func stop() { lock.withLock { stopped = true } }
}
