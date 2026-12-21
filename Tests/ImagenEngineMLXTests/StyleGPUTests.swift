import Foundation
import XCTest
@testable import ImagenCore
@testable import ImagenEngineMLX

/// One Create per style on this Mac's GPU, to look at whether each preset gives its look. Opt-in:
///
///     IMAGEN_MLX_TESTS=1 IMAGEN_MODELS_ROOT=<models> IMAGEN_CHECK_OUTPUT=<folder> swift test --filter StyleGPUTests
///
/// Runs at the Medium tier (q8, 1024 × 1024) with one seed, and never downloads: the q8 model must be installed.
/// `IMAGEN_CHECK_STYLES` picks the styles (comma-separated raw values; default six that cover every group); the images
/// are copied to `IMAGEN_CHECK_OUTPUT` as `style-<raw value>.png`.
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
        let runner = JobRunner(catalog: catalog, memory: SystemMemoryProbe(), forcedTier: .medium,
                               downloader: ModelDownloader(store: store), store: store,
                               engine: MLXImageEngine(catalog: catalog), outputFolder: folder.appendingPathComponent("out"),
                               history: HistoryStore(file: folder.appendingPathComponent("history.json")))
        let styles = environment["IMAGEN_CHECK_STYLES"].map { $0.split(separator: ",").compactMap { Style(rawValue: String($0)) } }
            ?? Self.defaultStyles
        let prompt = environment["IMAGEN_CHECK_PROMPT"] ?? "a black dog sitting on a city street at night"
        for style in styles {
            let start = ContinuousClock.now
            let url = try await runner.run(JobRequest(task: .create, style: style, prompt: prompt, seed: 1),
                                           confirmDownload: { _ in false }, events: { _ in })
            let image = try ImageLoader.load(url)
            print("check style \(style.rawValue): \(image.width)x\(image.height) in \(ContinuousClock.now - start)")
            XCTAssertEqual([image.width, image.height], [1024, 1024])
            if let output = environment["IMAGEN_CHECK_OUTPUT"] {
                let copy = URL(fileURLWithPath: output).appendingPathComponent("style-\(style.rawValue).png")
                try? FileManager.default.removeItem(at: copy)
                try FileManager.default.copyItem(at: url, to: copy)
            }
        }
    }
}
