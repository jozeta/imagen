import Accelerate
import CoreGraphics
import CoreML
import Darwin
import Foundation
import ImageIO
@testable import ImagenCore
@testable import ImagenEngineCoreML
import XCTest

/// Runs the real upscaler on this Mac's Neural Engine through `JobRunner`. Opt-in, because it needs the installed
/// upscaler and takes seconds:
///
///     IMAGEN_MLX_TESTS=1 swift test --filter UpscaleGPUTests
///
/// Downloads nothing: it skips unless the upscaler is installed under `IMAGEN_MODELS_ROOT` (default: the app's models
/// folder). Its files are hard-linked into a temporary models folder, so the compiled cache and everything else the
/// jobs write land there, never in the user's folder. `IMAGEN_CHECK_SOURCE` (a photo; default a generated 512² image)
/// and `IMAGEN_CHECK_OUTPUT` (a folder: the results are copied there as `u-<case>.png`). The memory peaks are read
/// for the whole process, so run each peak test alone:
///
///     IMAGEN_MLX_TESTS=1 swift test --filter UpscaleGPUTests/testPeakAt64MPTimesFour
final class UpscaleGPUTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var root: URL!
    private let catalog = ModelCatalog.bundled

    override func setUpWithError() throws {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
        let installed = environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ModelStore.defaultRoot
        let variant = try XCTUnwrap(catalog.variant(id: "realesrgan-x4plus"))
        try XCTSkipUnless(ModelStore(root: installed).isInstalled(variant, in: catalog),
                          "the upscaler isn't installed in \(installed.path)")
        root = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-upscale-gpu-\(UUID().uuidString)")
        let component = try XCTUnwrap(catalog.components(of: variant).first { $0.role == .upscaler })
        try Self.link(installed.appendingPathComponent(component.installPath),
                      into: root.appendingPathComponent(component.installPath))
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// Hard-links every file of `source` into `destination` (same volume), copying the small marker.
    private static func link(_ source: URL, into destination: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        let enumerator = manager.enumerator(at: source, includingPropertiesForKeys: [.isDirectoryKey])
        while let url = enumerator?.nextObject() as? URL {
            let relative = String(url.path.dropFirst(source.path.count + 1))
            let target = destination.appendingPathComponent(relative)
            if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                // The compiled cache isn't carried over: each run compiles into its own folder.
                if url.lastPathComponent.hasSuffix(".mlmodelc") {
                    enumerator?.skipDescendants()
                    continue
                }
                try manager.createDirectory(at: target, withIntermediateDirectories: true)
            } else if url.lastPathComponent.hasPrefix(".imagen-compiled") {
                continue
            } else if url.lastPathComponent.hasPrefix(".imagen") {
                try manager.copyItem(at: url, to: target)
            } else {
                try manager.linkItem(at: url, to: target)
            }
        }
    }

    // MARK: - Runs

    private func runner(_ upscaler: UpscaleEngine, history: String = "history.json") -> JobRunner {
        JobRunner(catalog: catalog, memory: SystemMemoryProbe(), chosenTier: nil, store: ModelStore(root: root),
                  engine: NoFluxEngine(), upscaler: upscaler, segmenter: NoSegmentEngine(),
                  outputFolder: root.appendingPathComponent("out"),
                  history: HistoryStore(file: root.appendingPathComponent(history)), faceDetector: { _ in false })
    }

    private func upscale(_ image: CGImage, _ factor: UpscaleFactor, with runner: JobRunner,
                         firstProgress: Clock? = nil) async throws -> (image: CGImage, seconds: Double) {
        let start = Date()
        let result = try await runner.run(JobRequest(task: .upscale, style: .standard, prompt: "", source: image,
                                                     upscaleFactor: factor)) { event in
            if case let .generating(fraction) = event, fraction > 0 { firstProgress?.mark() }
        }
        let seconds = Date().timeIntervalSince(start)
        return (try Self.load(result.file), seconds)
    }

    private func source() throws -> CGImage {
        if let path = environment["IMAGEN_CHECK_SOURCE"] { return try ImageLoader.load(URL(fileURLWithPath: path)) }
        return Self.generated(width: 512, height: 512)
    }

    private func keep(_ image: CGImage, _ name: String) throws {
        guard let folder = environment["IMAGEN_CHECK_OUTPUT"] else { return }
        try Self.write(image, to: URL(fileURLWithPath: folder).appendingPathComponent("u-\(name).png"))
    }

    // MARK: - Tests

    func testX4AndX2ThroughJobRunner() async throws {
        let image = try source()
        let jobs = runner(CoreMLUpscaleEngine(catalog: catalog))

        let four = try await upscale(image, .x4, with: jobs)
        XCTAssertEqual(four.image.width, image.width * 4)
        XCTAssertEqual(four.image.height, image.height * 4)
        let two = try await upscale(image, .x2, with: jobs)
        XCTAssertEqual(two.image.width, image.width * 2)
        XCTAssertEqual(two.image.height, image.height * 2)
        print("UPSCALE \(image.width)×\(image.height): ×4 \(String(format: "%.2f", four.seconds)) s (first, compiles), "
              + "×2 \(String(format: "%.2f", two.seconds)) s")
        try keep(four.image, "x4")
        try keep(two.image, "x2")

        let halved = try Self.lanczos(four.image, width: two.image.width, height: two.image.height)
        let difference = try Self.meanDifference(two.image, halved)
        print("UPSCALE ×2 vs Lanczos ½ of ×4: mean |Δ| \(String(format: "%.3f", difference))")
        XCTAssertLessThan(difference, 3)

        let pixels = try Self.rgba(four.image)
        for centre in Self.bandCentres(length: image.width) {
            let seam = Self.columnJump(pixels, at: centre * 4)
            let beside = (Self.columnJump(pixels, at: centre * 4 - 12) + Self.columnJump(pixels, at: centre * 4 + 12)) / 2
            print("UPSCALE seam at x \(centre * 4): \(String(format: "%.3f", seam)), beside \(String(format: "%.3f", beside))")
            XCTAssertLessThanOrEqual(seam, max(beside * 1.5, 0.5), "a visible seam at x \(centre * 4)")
        }
    }

    func testCompiledCacheReused() async throws {
        let image = Self.generated(width: 256, height: 256)
        let compiles = Counter()
        let compile: CompiledModelCache.Compile = { url in
            compiles.add()
            return try await MLModel.compileModel(at: url)
        }
        let loader: TileModelLoader = { try CoreMLTileModel(compiledURL: $0, computeUnits: $1) }

        _ = try await upscale(image, .x2, with: runner(CoreMLUpscaleEngine(catalog: catalog, compile: compile,
                                                                           loader: loader)))
        XCTAssertEqual(compiles.value, 1)
        let component = try XCTUnwrap(catalog.components.first { $0.role == .upscaler })
        let folder = root.appendingPathComponent(component.installPath)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent(".imagen-compiled-RealESRGAN-x4plus").path))

        let first = Clock()
        let again = try await upscale(image, .x2, with: runner(CoreMLUpscaleEngine(catalog: catalog, compile: compile,
                                                                                   loader: loader), history: "h2.json"),
                                      firstProgress: first)
        XCTAssertEqual(compiles.value, 1, "a new engine uses the cached compile")
        let load = try XCTUnwrap(first.seconds)
        print("UPSCALE cached: first tile done \(String(format: "%.2f", load)) s after the job started, "
              + "job \(String(format: "%.2f", again.seconds)) s")
        XCTAssertLessThan(load, 1.5, "load from the cache and the first tile")
    }

    /// 2000² × 4 = 64,000,000 pixels, the cap.
    func testPeakAt64MPTimesFour() async throws {
        try await measurePeak(side: 2000, factor: .x4)
    }

    /// 4000² × 2 = 64,000,000 pixels, the cap.
    func testPeakAt64MPTimesTwo() async throws {
        try await measurePeak(side: 4000, factor: .x2)
    }

    private func measurePeak(side: Int, factor: UpscaleFactor) async throws {
        let image = Self.generated(width: side, height: side)
        let before = Self.footprint()
        let result = try await upscale(image, factor, with: runner(CoreMLUpscaleEngine(catalog: catalog)))
        let after = Self.footprint()
        XCTAssertEqual(result.image.width * result.image.height, OutputLimits.maxPixels)
        let peak = try XCTUnwrap(catalog.variant(id: "realesrgan-x4plus")?.peaks.first?.bytes)
        print("UPSCALE peak \(side)² ×\(factor.rawValue): \(after.peak) bytes (before the job \(before.peak), "
              + "now \(after.current)), \(String(format: "%.1f", result.seconds)) s; catalog peak \(peak)")
        XCTAssertLessThanOrEqual(after.peak, UInt64(peak), "the catalog's peak is too low")
        try keep(result.image, "peak-\(side)-x\(factor.rawValue)")
    }
}

// MARK: - Helpers

/// FLUX must never run for Upscale.
/// Upscale never clicks.
private struct NoSegmentEngine: SegmentEngine {
    func prepare(_ image: SegmentImage) async throws { XCTFail("the segmenter ran for an upscale") }
    func segment(_ request: SegmentRequest) async throws -> RegionMask? {
        XCTFail("the segmenter ran for an upscale")
        return nil
    }
    func releaseMemory() async {}
}

private struct NoFluxEngine: ImageEngine {
    func run(_ request: EngineRequest, progress: @Sendable (Double) -> Void) async throws -> CGImage {
        XCTFail("FLUX ran for an upscale")
        throw CancellationError()
    }

    func improve(_ request: ImproveRequest, onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        XCTFail("Improve ran for an upscale")
        throw CancellationError()
    }

    func releaseMemory() async {}
}

/// An image's RGBA bytes.
private struct Pixels {
    let bytes: [UInt8]
    let width: Int
    let height: Int
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

/// The time from its creation to the first `mark()`.
private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private let start = Date()
    private var marked: Double?
    var seconds: Double? { lock.withLock { marked } }
    func mark() { lock.withLock { if marked == nil { marked = Date().timeIntervalSince(start) } } }
}

private extension UpscaleGPUTests {
    /// The process's physical footprint now and its peak so far (`TASK_VM_INFO`).
    static func footprint() -> (current: UInt64, peak: UInt64) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (info.phys_footprint, UInt64(info.ledger_phys_footprint_peak))
    }

    /// A gradient with hard edges and fine detail, so seams and blur would show.
    static func generated(width: Int, height: Int) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            for col in 0..<width {
                let index = (row * width + col) * 4
                let checker = ((row / 37) + (col / 53)) % 2 == 0
                let ripple = UInt8(truncatingIfNeeded: (row * 7 + col * 3) % 64)
                pixels[index] = UInt8(col * 255 / max(width - 1, 1))
                pixels[index + 1] = checker ? 200 : UInt8(row * 255 / max(height - 1, 1))
                pixels[index + 2] = ripple &+ (checker ? 120 : 20)
            }
        }
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return context.makeImage()!
    }

    static func load(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }

    static func write(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// RGBA bytes, 8 bits each, sRGB.
    static func rgba(_ image: CGImage) throws -> Pixels {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        guard let context = CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Pixels(bytes: bytes, width: image.width, height: image.height)
    }

    /// `image` scaled to `width` × `height` with vImage's Lanczos.
    static func lanczos(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        let pixels = try rgba(image)
        var bytes = pixels.bytes
        let sourceWidth = pixels.width, sourceHeight = pixels.height
        var out = [UInt8](repeating: 0, count: width * height * 4)
        let error = bytes.withUnsafeMutableBytes { source in
            out.withUnsafeMutableBytes { destination in
                var from = vImage_Buffer(data: source.baseAddress, height: vImagePixelCount(sourceHeight),
                                         width: vImagePixelCount(sourceWidth), rowBytes: sourceWidth * 4)
                var into = vImage_Buffer(data: destination.baseAddress, height: vImagePixelCount(height),
                                         width: vImagePixelCount(width), rowBytes: width * 4)
                return vImageScale_ARGB8888(&from, &into, nil, vImage_Flags(kvImageHighQualityResampling))
            }
        }
        guard error == kvImageNoError else { throw CocoaError(.fileReadCorruptFile) }
        let context = CGContext(data: &out, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return context.makeImage()!
    }

    /// The mean absolute difference of the colour channels, 0…255.
    static func meanDifference(_ first: CGImage, _ second: CGImage) throws -> Double {
        let one = try rgba(first), two = try rgba(second)
        precondition(one.bytes.count == two.bytes.count)
        var total = 0
        for index in stride(from: 0, to: one.bytes.count, by: 4) {
            for channel in 0..<3 { total += abs(Int(one.bytes[index + channel]) - Int(two.bytes[index + channel])) }
        }
        return Double(total) / Double(one.bytes.count / 4 * 3)
    }

    /// The centres of the bands where tile columns overlap, in input pixels.
    static func bandCentres(length: Int) -> [Int] {
        let origins = UpscaleTiling.axisOrigins(length: length)
        return origins.dropFirst().map { $0 + UpscaleTiling.defaultBand / 2 }
    }

    /// The mean colour jump between `column - 1` and `column`, over all rows.
    static func columnJump(_ image: Pixels, at column: Int) -> Double {
        var total = 0
        for row in 0..<image.height {
            let left = (row * image.width + column - 1) * 4, right = left + 4
            for channel in 0..<3 { total += abs(Int(image.bytes[left + channel]) - Int(image.bytes[right + channel])) }
        }
        return Double(total) / Double(image.height * 3)
    }
}
