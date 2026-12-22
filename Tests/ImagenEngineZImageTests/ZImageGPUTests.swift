import CoreGraphics
import Darwin
import Foundation
import XCTest
@testable import ImagenCore
@testable import ImagenEngineZImage

/// Z-Image Turbo on the GPU: one image through `ZImageEngine`, and its peak memory for one Create side per process, so
/// the catalog's peaks are measured, not estimated. Opt-in, needs Z-Image installed, downloads nothing.
/// `scripts/measure-zimage-peaks.sh` runs every side twice, one process each, and prints the catalog's `peaks` array;
/// one side by hand:
///
///     IMAGEN_MLX_TESTS=1 IMAGEN_MODELS_ROOT=<folder> IMAGEN_PEAK_SIDE=1024 \
///       swift test --filter ZImageGPUTests/testMeasureOneSide
///
/// The recipe is the spike's: 8 steps, no CFG, a square side, an ordinary prompt, seed 42, straight through the engine
/// (no memory guard, which would step the estimated peaks down). The peak is the process's peak physical footprint; a
/// watchdog ends the process (exit 3, a `PEAK-ABORT` line) past `IMAGEN_PEAK_LIMIT_GB` (default 82 % of this Mac's
/// memory) or `IMAGEN_PEAK_TIMEOUT` seconds (default 600).
final class ZImageGPUTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    private var modelsRoot: URL {
        environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? ModelStore.defaultRoot
    }

    /// Z-Image, installed and checked in the models folder; skips otherwise.
    private func installedVariant() async throws -> ModelVariant {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
        // IMAGEN_ZIMAGE_VARIANT measures another precision (zimage-turbo-bf16, zimage-base, zimage-beyond-reality); 4-bit by default.
        let id = environment["IMAGEN_ZIMAGE_VARIANT"] ?? "zimage-turbo"
        let variant = try XCTUnwrap(ModelCatalog.bundled.variant(id: id).flatMap { $0.isAdult ? $0 : nil })
        let store = ModelStore(root: modelsRoot)
        try XCTSkipUnless(store.isPresent(variant, in: .bundled), "\(variant.id) is not installed in \(modelsRoot.path)")
        // As the app does at launch: files without a verified stamp are hashed once.
        _ = try await ModelCheck.run(store.uncheckedComponents(in: .bundled), in: store) { _ in }
        try XCTSkipUnless(store.isInstalled(variant, in: .bundled), "\(variant.id) didn't pass its SHA-256 check")
        return variant
    }

    /// Text to image, or with `IMAGEN_IMG2IMG_SOURCE` (a picture file) Uncensored Replace's image to image on that
    /// picture stretched to side × side (the kind printed is then "replace").
    private func request(_ variant: ModelVariant, side: Int) throws -> EngineRequest {
        var input = EngineInput.text
        var prompt = "a lighthouse on a rocky coast at dusk, detailed, photograph"
        if let path = environment["IMAGEN_IMG2IMG_SOURCE"] {
            let source = try ImageLoader.load(URL(fileURLWithPath: path))
            let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            let crop = try XCTUnwrap(context.makeImage())
            input = .inpaint(image: crop, mask: crop)
            prompt = "a red and white striped lighthouse on a rocky coast at dusk, detailed, photograph"
        }
        return EngineRequest(variant: variant, modelDirectory: modelsRoot, input: input, prompt: prompt, width: side,
                             height: side, steps: variant.defaultSteps, seed: 42)
    }

    private var kind: String { environment["IMAGEN_IMG2IMG_SOURCE"] == nil ? "create" : "replace" }

    /// Prints `SIDE <side>` for every peak the catalog lists (the script's work list).
    func testListSides() async throws {
        let variant = try await installedVariant()
        for peak in variant.peaks { print("SIDE \(peak.side)") }
    }

    /// One 768² image with an ordinary prompt, written to `IMAGEN_CHECK_OUTPUT` when set.
    func testMakesAnImage() async throws {
        let variant = try await installedVariant()
        let engine = ZImageEngine()
        let image = try await engine.run(try request(variant, side: 768)) { _ in }
        await engine.releaseMemory()
        XCTAssertEqual([image.width, image.height], [768, 768])
        if let output = environment["IMAGEN_CHECK_OUTPUT"] {
            let url = URL(fileURLWithPath: output, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try ImageExporter.writePNG(image, to: url.appendingPathComponent("zimage-\(kind)-768.png"))
        }
    }

    func testMeasureOneSide() async throws {
        let variant = try await installedVariant()
        let side = try XCTUnwrap(environment["IMAGEN_PEAK_SIDE"].flatMap(Int.init), "set IMAGEN_PEAK_SIDE")
        let watchdog = Watchdog(limitBytes: limitBytes, timeout: environment["IMAGEN_PEAK_TIMEOUT"].flatMap(Double.init) ?? 600,
                                cell: "\(variant.id) \(kind) \(side)")
        watchdog.start()
        let engine = ZImageEngine()
        let started = Date()
        let image = try await engine.run(try request(variant, side: side)) { _ in }
        XCTAssertEqual(image.width, side)
        let seconds = Date().timeIntervalSince(started)
        await engine.releaseMemory()
        watchdog.stop()
        print(String(format: "PEAK {\"kind\": \"%@\", \"side\": %d, \"bytes\": %lld} variant %@, %.1f s, %.2f GB",
                     kind, side, Footprint.peak, variant.id, seconds, Double(Footprint.peak) / 1e9))
    }

    private var limitBytes: Int64 {
        if let gigabytes = environment["IMAGEN_PEAK_LIMIT_GB"].flatMap(Double.init) { return Int64(gigabytes * 1e9) }
        return Int64(Double(ProcessInfo.processInfo.physicalMemory) * 0.82)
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

/// Ends the process when the footprint or the time passes its limit, so a side that doesn't fit can't swap the Mac to
/// a crawl.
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
