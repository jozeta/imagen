import Foundation
import XCTest
@testable import ImagenCore
@testable import ImagenEngineMLX

/// The Create screen's state driving the real job runner and the real engine on this Mac's GPU. Opt-in:
///
///     IMAGEN_MLX_TESTS=1 IMAGEN_MODELS_ROOT=<models> swift test --filter StudioGPUTests
///
/// Downloads (after an automatic "yes") whatever the models folder is missing. Writes the image and the history to a
/// temporary folder; `IMAGEN_CHECK_OUTPUT` keeps a copy of the image there.
@MainActor
final class StudioGPUTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    override func setUpWithError() throws {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
    }

    func testCreatesALighthouseThroughTheStudio() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-studio-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ModelStore.defaultRoot
        let catalog = ModelCatalog.bundled
        let store = ModelStore(root: root)
        let relay = ConsentRelay()
        let history = HistoryStore(file: folder.appendingPathComponent("history.json"))
        let runner = JobRunner(catalog: catalog, memory: SystemMemoryProbe(), forcedTier: nil,
                               downloader: ModelDownloader(store: store), store: store,
                               engine: MLXImageEngine(catalog: catalog), outputFolder: folder.appendingPathComponent("out"),
                               history: history, confirmDownload: { await relay.ask($0) })
        let state = StudioState(runner: runner, relay: relay, history: history)
        state.profile = .photo
        state.aspect = .square
        state.prompt = "a lighthouse at dusk"
        var phases = [Self.name(state.phase)]

        state.generate()

        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(900)
        while state.isRunning, clock.now < deadline {
            if state.pendingConsent != nil { state.answerConsent(true) }
            let name = Self.name(state.phase)
            if phases.last != name { phases.append(name) }
            try await Task.sleep(for: .milliseconds(20))
        }
        phases.append(Self.name(state.phase))
        print("check studio: phases \(phases)")

        guard case let .done(url) = state.phase else {
            return XCTFail("expected done, got \(state.phase)")
        }
        XCTAssertEqual(phases.first, "idle")
        XCTAssertTrue(phases.contains("generating"), "\(phases)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(state.history.first?.file, url)
        XCTAssertEqual(state.history.first?.prompt, "a lighthouse at dusk")
        let saved = await history.all()
        XCTAssertEqual(saved.first?.file, url)
        let image = try ImageLoader.load(url)
        print("check studio: \(image.width)x\(image.height) \(state.history.first?.variantID ?? "?")")
        if let output = environment["IMAGEN_CHECK_OUTPUT"] {
            let copy = URL(fileURLWithPath: output).appendingPathComponent("studio-lighthouse.png")
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: url, to: copy)
        }
    }

    private static func name(_ phase: StudioState.Phase) -> String {
        switch phase {
        case .idle: return "idle"
        case .downloading: return "downloading"
        case .generating: return "generating"
        case .failed: return "failed"
        case .done: return "done"
        }
    }
}
