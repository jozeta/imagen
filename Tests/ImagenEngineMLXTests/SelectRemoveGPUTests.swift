import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore
import ImagenEngineCoreML
@testable import ImagenEngineMLX

/// Click-to-select end to end through the studio: SAM on the Neural Engine picks the mask, FLUX edits it. Opt-in, and
/// needs FLUX.2 Klein 4B and SAM 2.1 Tiny installed, and `IMAGEN_CHECK_SOURCE` (the README's lighthouse):
///
///     IMAGEN_MLX_TESTS=1 IMAGEN_MODELS_ROOT=<models> IMAGEN_CHECK_SOURCE=<lighthouse> \
///         IMAGEN_CHECK_OUTPUT=<folder> swift test --filter SelectRemoveGPUTests
///
/// `IMAGEN_CHECK_POINT` (`x,y` fractions, default the tower at 0.635,0.30) is the object; the sky is clicked at
/// 0.2,0.15. Outputs `s-remove.png` (the tower removed) and `s-replace.png` (the sky replaced, the tower kept).
@MainActor
final class SelectRemoveGPUTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    override func setUpWithError() throws {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
        try XCTSkipUnless(environment["IMAGEN_CHECK_SOURCE"] != nil, "needs IMAGEN_CHECK_SOURCE")
    }

    private func makeStudio() throws -> StudioState {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-select-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let root = environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ModelStore.defaultRoot
        let catalog = ModelCatalog.bundled
        let store = ModelStore(root: root)
        let sam = try XCTUnwrap(catalog.variant(id: "sam2-1-tiny"))
        try XCTSkipUnless(store.isInstalled(sam, in: catalog), "SAM isn't installed in \(root.path)")
        let history = HistoryStore(file: folder.appendingPathComponent("history.json"))
        let runner = JobRunner(catalog: catalog, memory: SystemMemoryProbe(), chosenTier: .medium, store: store,
                               engine: MLXImageEngine(catalog: catalog), upscaler: CoreMLUpscaleEngine(catalog: catalog),
                               segmenter: CoreMLSegmentEngine(catalog: catalog),
                               outputFolder: folder.appendingPathComponent("out"), history: history)
        return StudioState(runner: runner, history: history)
    }

    private func open(_ state: StudioState, task: ImageTask) async throws -> CGImage {
        let key = state.imageKey
        state.open(URL(fileURLWithPath: try XCTUnwrap(environment["IMAGEN_CHECK_SOURCE"])))
        try await waitFor({ state.imageKey != key && state.source != nil }, timeout: .seconds(30))
        state.editTask = task
        state.maskTool = .select
        return try XCTUnwrap(state.source)
    }

    private func click(_ state: StudioState, _ image: CGImage, _ across: Double, _ down: Double, _ mode: SelectMode)
        async throws {
        state.select(at: CGPoint(x: across * Double(image.width), y: down * Double(image.height)), mode: mode)
        try await waitFor({ !state.isSelecting }, timeout: .seconds(60))
        print("check select: \(mode) at \(across),\(down): \(state.selectAnnouncement ?? "-")")
    }

    private func finish(_ state: StudioState, _ name: String) async throws {
        state.edit()
        try await waitFor({ !state.isRunning }, timeout: .seconds(900))
        guard case let .done(url) = state.phase else { return XCTFail("expected done, got \(state.phase)") }
        if let output = environment["IMAGEN_CHECK_OUTPUT"] {
            let copy = URL(fileURLWithPath: output).appendingPathComponent("s-\(name).png")
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
        }
    }

    private var objectPoint: (Double, Double) {
        let parts = (environment["IMAGEN_CHECK_POINT"] ?? "0.635,0.30").split(separator: ",").compactMap { Double($0) }
        return (parts.first ?? 0.635, parts.dropFirst().first ?? 0.30)
    }

    func testClickTheTowerAndRemoveIt() async throws {
        let state = try makeStudio()
        let image = try await open(state, task: .remove)
        try await click(state, image, objectPoint.0, objectPoint.1, .replace)
        XCTAssertEqual(state.maskLayers.count, 1)
        try await finish(state, "remove")
    }

    func testClickTheSkyKeepTheTowerAndReplaceIt() async throws {
        let state = try makeStudio()
        let image = try await open(state, task: .replace)
        try await click(state, image, 0.2, 0.15, .replace)
        try await click(state, image, objectPoint.0, objectPoint.1, .subtract)
        XCTAssertEqual(state.maskLayers.count, 2)
        state.editPrompt = "a stormy sky"
        try await finish(state, "replace")
    }
}

private extension XCTestCase {
    /// Polls the main actor until `condition` holds.
    @MainActor
    func waitFor(_ condition: @MainActor () -> Bool, timeout: Duration) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else { return XCTFail("timed out waiting") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
