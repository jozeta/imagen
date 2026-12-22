import Foundation
import XCTest
@testable import ImagenCore
import ImagenEngineCoreML
@testable import ImagenEngineMLX

/// One Create per style on this Mac's GPU, to look at whether each preset gives its look. Opt-in:
///
///     IMAGEN_MLX_TESTS=1 IMAGEN_MODELS_ROOT=<models> IMAGEN_CHECK_OUTPUT=<folder> swift test --filter StyleGPUTests
///
/// Runs at the Medium tier (q8, 1024 × 1024) with one seed, and never downloads: the q8 model must be installed.
/// `IMAGEN_CHECK_STYLES` picks the styles (comma-separated raw values; default six that cover every group); the images
/// are copied to `IMAGEN_CHECK_OUTPUT` as `style-<raw value>.png` (`-s<seed>` added for seeds other than 1).
/// `IMAGEN_CHECK_SEEDS` (comma-separated, default 1) runs each style with each seed.
final class StyleGPUTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    static let defaultStyles: [Style] = [.cinematic, .watercolour, .darkAntihero, .silverAge, .pixelArt, .sticker]

    override func setUpWithError() throws {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
    }

    func testEachStyleMakesAnImage() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-styles-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let root = environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ModelStore.defaultRoot
        let catalog = ModelCatalog.bundled
        let store = ModelStore(root: root)
        let runner = JobRunner(catalog: catalog, memory: SystemMemoryProbe(), chosenTier: .medium, store: store,
                               engine: MLXImageEngine(catalog: catalog),
                               upscaler: CoreMLUpscaleEngine(catalog: catalog), segmenter: NoSegmentEngine(),
                               outputFolder: folder.appendingPathComponent("out"),
                               history: HistoryStore(file: folder.appendingPathComponent("history.json")))
        let styles = environment["IMAGEN_CHECK_STYLES"].map { $0.split(separator: ",").compactMap { Style(rawValue: String($0)) } }
            ?? Self.defaultStyles
        let prompt = environment["IMAGEN_CHECK_PROMPT"] ?? "a black dog sitting on a city street at night"
        let seeds: [UInt64] = environment["IMAGEN_CHECK_SEEDS"].map { $0.split(separator: ",").compactMap { UInt64(String($0)) } }
            ?? [1]
        for style in styles {
            for seed in seeds { try await check(style, seed: seed, prompt: prompt, runner: runner) }
        }
    }

    private func check(_ style: Style, seed: UInt64, prompt: String, runner: JobRunner) async throws {
        let start = ContinuousClock.now
        let url = try await runner.run(JobRequest(task: .create, style: style, prompt: prompt, seed: seed), events: { _ in }).file
        let image = try ImageLoader.load(url)
        print("check style \(style.rawValue) seed \(seed): \(image.width)x\(image.height) in \(ContinuousClock.now - start)")
        XCTAssertEqual([image.width, image.height], [1024, 1024])
        guard let output = environment["IMAGEN_CHECK_OUTPUT"] else { return }
        let name = "style-\(style.rawValue)\(seed == 1 ? "" : "-s\(seed)").png"
        let copy = URL(fileURLWithPath: output).appendingPathComponent(name)
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: url, to: copy)
    }
}
