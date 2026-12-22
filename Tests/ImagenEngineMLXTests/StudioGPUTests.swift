import Foundation
import XCTest
@testable import ImagenCore
import ImagenEngineCoreML
@testable import ImagenEngineMLX

/// The studio's state driving the real job runner and the real engine on this Mac's GPU. Opt-in:
///
///     IMAGEN_MLX_TESTS=1 IMAGEN_MODELS_ROOT=<models> swift test --filter StudioGPUTests
///
/// Needs the models installed (Settings → Models); jobs never download. Writes the images and the history to a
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
    private func makeStudio(tier: MemoryTier? = nil) -> (StudioState, HistoryStore) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-studio-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let root = environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ModelStore.defaultRoot
        let catalog = ModelCatalog.bundled
        let store = ModelStore(root: root)
        let history = HistoryStore(file: folder.appendingPathComponent("history.json"))
        let runner = JobRunner(catalog: catalog, memory: SystemMemoryProbe(), chosenTier: tier, store: store,
                               engine: MLXImageEngine(catalog: catalog),
                               upscaler: CoreMLUpscaleEngine(catalog: catalog), segmenter: NoSegmentEngine(),
                               outputFolder: folder.appendingPathComponent("out"),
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

    /// A reference image through Generate Image with the real Cartoon and Manga / anime presets at the medium tier, as
    /// the prompt bar runs it (Add images…, then Create). Needs `IMAGEN_CHECK_REFERENCE` (a portrait) and
    /// `IMAGEN_CHECK_OUTPUT` (the results, `r3-*.png`, to look at: no speech bubbles or captions).
    func testAReferenceAsACartoonAndAMangaCharacterThroughTheStudio() async throws {
        guard let reference = environment["IMAGEN_CHECK_REFERENCE"], let output = environment["IMAGEN_CHECK_OUTPUT"] else {
            throw XCTSkip("set IMAGEN_CHECK_REFERENCE and IMAGEN_CHECK_OUTPUT to run the reference check")
        }
        let (state, history) = makeStudio(tier: .medium)
        state.addReferences([URL(fileURLWithPath: reference)])
        while state.isAddingReferences { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(state.references.count, 1, state.referenceMessage ?? "")
        for (style, name, words) in [(Style.cartoon, "cartoon", "a cartoon"), (.mangaAnime, "manga", "a manga")] {
            state.style = style
            state.prompt = "the woman from image 1 as \(words) character"
            let start = ContinuousClock.now
            state.generate()
            while state.isRunning { try await Task.sleep(for: .milliseconds(50)) }
            guard case let .done(url) = state.phase else { return XCTFail("\(name): expected done, got \(state.phase)") }
            let item = await history.all().first
            XCTAssertEqual(item?.references.count, 1)
            let image = try ImageLoader.load(url)
            print("check r3 \(name): \(image.width)x\(image.height) \(item?.variantID ?? "?") "
                + "\(ContinuousClock.now - start) stepped down \(state.steppedDown)")
            let copy = URL(fileURLWithPath: output).appendingPathComponent("r3-\(name).png")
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

    /// Extend Wider with no description, keeps the result, then Extend Taller on it, as the Edit screen runs them. Needs
    /// `IMAGEN_CHECK_SOURCE`; `IMAGEN_CHECK_OUTPUT` keeps `extend-*.png` to look at.
    func testExtendsAPhotoTwiceThroughTheStudio() async throws {
        guard let sourcePath = environment["IMAGEN_CHECK_SOURCE"] else {
            throw XCTSkip("set IMAGEN_CHECK_SOURCE (and IMAGEN_CHECK_OUTPUT to keep the results) to run the Extend check")
        }
        let (state, history) = makeStudio()
        let tier = MemoryTier.tier(forPhysicalMemory: SystemMemoryProbe().physicalMemory)
        state.setExtendSide(WorkSizes.maxSide(tier: tier, kind: .extend, style: .standard) ?? 1024)
        state.mode = .edit
        state.open(URL(fileURLWithPath: sourcePath))
        try await waitUntil(timeout: .seconds(30)) { !state.isOpening }
        XCTAssertNotNil(state.source, "the photo didn't open: \(state.phase)")
        state.editTask = .extend
        state.editPrompt = ""

        for layout in [ExtendLayout.wider, .taller] {
            let before = try XCTUnwrap(state.source)
            state.chooseExtendLayout(layout)
            XCTAssertEqual(state.extendLayout, layout, "\(layout) isn't offered for \(before.width)x\(before.height)")
            let planned = try XCTUnwrap(state.extendPreviewSize)
            let note = state.extendNote ?? ""
            let started = Date()
            state.edit()
            XCTAssertTrue(state.isRunning, "\(layout) didn't start: \(state.phase)")
            try await waitUntil(timeout: .seconds(900)) { !state.isRunning }
            guard case let .done(url) = state.phase, state.editResult == url else {
                return XCTFail("\(layout): expected a result, got \(state.phase)")
            }
            let result = try ImageLoader.load(url)
            XCTAssertEqual([result.width, result.height], [Int(planned.width), Int(planned.height)], "\(layout)")
            let item = await history.all().first
            XCTAssertEqual(item?.task, .extend)
            XCTAssertEqual(item?.layout, layout)
            XCTAssertEqual(state.history.first.map(StudioState.historyLabel), StudioState.extendedCaption(layout))
            print(String(format: "check extend %@: %.1f s, %dx%d -> %dx%d, %@, %@", layout.rawValue,
                         Date().timeIntervalSince(started), before.width, before.height, result.width, result.height,
                         item?.variantID ?? "?", note))
            if let output = environment["IMAGEN_CHECK_OUTPUT"] {
                let copy = URL(fileURLWithPath: output).appendingPathComponent("extend-\(layout.rawValue).png")
                try? FileManager.default.removeItem(at: copy)
                try FileManager.default.copyItem(at: url, to: copy)
            }
            state.useResultAsSource()
            try await waitUntil(timeout: .seconds(30)) { state.source?.width == result.width && !state.isOpening }
            XCTAssertEqual(state.editTask, .extend)
        }
    }

    /// Upscale ×2, keeps the result, then Upscale ×2 again, as the Edit screen runs them (no text). Needs
    /// `IMAGEN_CHECK_SOURCE` and the upscaler; `IMAGEN_CHECK_OUTPUT` keeps `up-*.png` to look at.
    func testUpscalesAPhotoTwiceThroughTheStudio() async throws {
        guard let sourcePath = environment["IMAGEN_CHECK_SOURCE"] else {
            throw XCTSkip("set IMAGEN_CHECK_SOURCE (and IMAGEN_CHECK_OUTPUT to keep the results) to run the Upscale check")
        }
        let (state, history) = makeStudio()
        state.mode = .edit
        state.open(URL(fileURLWithPath: sourcePath))
        try await waitUntil(timeout: .seconds(30)) { !state.isOpening }
        XCTAssertNotNil(state.source, "the photo didn't open: \(state.phase)")
        state.editTask = .upscale
        state.editPrompt = "left in the field"

        for round in 1...2 {
            let before = try XCTUnwrap(state.source)
            state.chooseUpscaleFactor(.x2)
            XCTAssertEqual(state.upscaleFactor, .x2, "×2 isn't offered for \(before.width)x\(before.height)")
            let started = Date()
            state.edit()
            XCTAssertTrue(state.isRunning, "round \(round) didn't start: \(state.phase)")
            try await waitUntil(timeout: .seconds(600)) { !state.isRunning }
            guard case let .done(url) = state.phase, state.editResult == url else {
                return XCTFail("round \(round): expected a result, got \(state.phase)")
            }
            let result = try ImageLoader.load(url)
            XCTAssertEqual([result.width, result.height], [before.width * 2, before.height * 2])
            let item = await history.all().first
            XCTAssertEqual(item?.task, .upscale)
            XCTAssertEqual(item?.upscaleFactor, .x2)
            XCTAssertEqual(item?.prompt, "", "Upscale keeps no text")
            XCTAssertEqual(state.history.first.map(StudioState.historyLabel), "Upscaled ×2")
            print(String(format: "check upscale %d: %.1f s, %dx%d -> %dx%d, %@", round, Date().timeIntervalSince(started),
                         before.width, before.height, result.width, result.height, item?.variantID ?? "?"))
            if let output = environment["IMAGEN_CHECK_OUTPUT"] {
                let copy = URL(fileURLWithPath: output).appendingPathComponent("up-\(round).png")
                try? FileManager.default.removeItem(at: copy)
                try FileManager.default.copyItem(at: url, to: copy)
            }
            state.useResultAsSource()
            try await waitUntil(timeout: .seconds(60)) { state.source?.width == result.width && !state.isOpening }
            XCTAssertEqual(state.editTask, .upscale)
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
        case .generating: return "generating"
        case .failed: return "failed"
        case .done: return "done"
        }
    }
}
