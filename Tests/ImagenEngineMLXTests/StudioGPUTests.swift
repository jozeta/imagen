import Foundation
import XCTest
@testable import ImagenCore
@testable import ImagenEngineMLX

/// The studio's state driving the real job runner and the real engine on this Mac's GPU. Opt-in:
///
///     IMAGEN_MLX_TESTS=1 IMAGEN_MODELS_ROOT=<models> swift test --filter StudioGPUTests
///
/// Downloads (after an automatic "yes") whatever the models folder is missing. Writes the images and the history to a
/// temporary folder; `IMAGEN_CHECK_OUTPUT` keeps a copy of the images there. The edit check also needs
/// `IMAGEN_CHECK_SOURCE` (a photo) and takes `IMAGEN_CHECK_MASK` (`x,y,width,height` of the object; default the bench
/// in the engine check's photo, `110,470,840,400`).
@MainActor
final class StudioGPUTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    override func setUpWithError() throws {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
    }

    /// The app's wiring on a temporary output folder and history.
    private func makeStudio() -> (StudioState, HistoryStore) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-studio-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let root = environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ModelStore.defaultRoot
        let catalog = ModelCatalog.bundled
        let store = ModelStore(root: root)
        let history = HistoryStore(file: folder.appendingPathComponent("history.json"))
        let runner = JobRunner(catalog: catalog, memory: SystemMemoryProbe(), chosenTier: nil,
                               downloader: ModelDownloader(store: store), store: store,
                               engine: MLXImageEngine(catalog: catalog), outputFolder: folder.appendingPathComponent("out"),
                               history: history)
        return (StudioState(runner: runner, history: history), history)
    }

    func testCreatesALighthouseThroughTheStudio() async throws {
        let (state, history) = makeStudio()
        state.style = .standard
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

    /// Replace, Remove by name, Remove by fill and Edit by instruction on a photo, as the Edit screen runs them.
    func testEditsAPhotoThroughTheStudio() async throws {
        guard let sourcePath = environment["IMAGEN_CHECK_SOURCE"] else {
            throw XCTSkip("set IMAGEN_CHECK_SOURCE (and IMAGEN_CHECK_OUTPUT to keep the results) to run the edit check")
        }
        let maskRect = try Self.rect(environment["IMAGEN_CHECK_MASK"] ?? "110,470,840,400")
        let (state, _) = makeStudio()
        state.open(URL(fileURLWithPath: sourcePath))
        try await waitUntil(timeout: .seconds(30)) { !state.isOpening }
        let source = try XCTUnwrap(state.source, "the photo didn't open: \(state.phase)")
        Self.fill(maskRect).forEach(state.addStroke)
        state.style = .standard

        struct Edit {
            let name: String, task: ImageTask, text: String, target: String
        }
        let edits = [
            Edit(name: "replace-boat", task: .replace, text: "a small wooden boat", target: ""),
            Edit(name: "remove-bench", task: .remove, text: "", target: "bench"),
            Edit(name: "remove-fill", task: .remove, text: "", target: ""),
            Edit(name: "instruct-night", task: .instruct, text: "make it night", target: ""),
        ]
        for edit in edits {
            state.editTask = edit.task
            state.editPrompt = edit.text
            state.removeTarget = edit.target
            let started = Date()
            state.edit()
            XCTAssertTrue(state.isRunning, "\(edit.name) didn't start: \(state.phase)")
            try await waitUntil(timeout: .seconds(900)) {
                if state.pendingConsent != nil { state.answerConsent(true) }
                return !state.isRunning
            }
            let seconds = Date().timeIntervalSince(started)
            guard case let .done(url) = state.phase, state.editResult == url else {
                return XCTFail("\(edit.name): expected a result, got \(state.phase)")
            }
            let result = try ImageLoader.load(url)
            if edit.task == .instruct {
                // The whole image within the work size's pixel budget (at most 1536² on any Mac).
                XCTAssertLessThanOrEqual(result.width * result.height, 1536 * 1536, edit.name)
            } else {
                XCTAssertEqual([result.width, result.height], [source.width, source.height], edit.name)
            }
            print(String(format: "check edit %@: %.1f s, %dx%d, %@", edit.name, seconds, result.width, result.height,
                         state.history.first?.variantID ?? "?"))
            if let output = environment["IMAGEN_CHECK_OUTPUT"] {
                let copy = URL(fileURLWithPath: output).appendingPathComponent("edit-\(edit.name).png")
                try? FileManager.default.removeItem(at: copy)
                try FileManager.default.copyItem(at: url, to: copy)
            }
            state.discardEditResult()
        }
    }

    private func waitUntil(timeout: Duration, _ condition: @MainActor () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            guard clock.now < deadline else { return XCTFail("timed out") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Horizontal brush strokes that paint the whole rectangle (as the engine check painted the bench).
    private static func fill(_ rect: CGRect) -> [BrushStroke] {
        let radius: CGFloat = 24
        return stride(from: rect.minY + radius, through: rect.maxY - radius + 1, by: radius).map { row in
            BrushStroke(points: [CGPoint(x: rect.minX + radius, y: row), CGPoint(x: rect.maxX - radius, y: row)],
                        radius: radius, erases: false)
        }
    }

    private static func rect(_ text: String) throws -> CGRect {
        let values = text.split(separator: ",").compactMap { Double($0) }
        guard values.count == 4 else { throw CocoaError(.formatting) }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }

    private static func name(_ phase: StudioState.Phase) -> String {
        switch phase {
        case .idle: return "idle"
        case .checking: return "checking"
        case .downloading: return "downloading"
        case .generating: return "generating"
        case .failed: return "failed"
        case .done: return "done"
        }
    }
}
