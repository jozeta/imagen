import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import ImagenCore

/// Extend through the job runner: the requests the engine gets, the saved PNG, the checks before anything loads, and
/// cancelling a two-pass Zoom out.
extension JobRunnerTests {
    private func extendRequest(_ layout: ExtendLayout?, prompt: String = "", source: CGImage,
                               seed: UInt64 = 5) -> JobRequest {
        JobRequest(task: .extend, style: .watercolour, prompt: prompt, source: source, layout: layout, seed: seed)
    }

    private struct ExtendInput {
        let canvas: CGImage
        let mask: CGImage
        let reference: CGImage
    }

    private func extendInput(_ request: EngineRequest) throws -> ExtendInput {
        guard case let .extend(canvas, mask, reference) = request.input else {
            XCTFail("Expected an extend input, got \(request.input)")
            throw FakeEngineError.boom
        }
        return ExtendInput(canvas: canvas, mask: mask, reference: reference)
    }

    func testWiderSendsOneExtendRunAndPastesTheOriginalBack() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, history) = makeRunner(fixture, engine: engine)
        let source = ExtendCanvasTests.pattern(1001, 777)
        let geometry = try ExtendGeometry.plan(source: CGSize(width: 1001, height: 777), layout: .wider, side: 1536).get()

        let url = try await runner.run(extendRequest(.wider, source: source)) { _ in }

        let sent = await engine.requests
        XCTAssertEqual(sent.count, 1)
        let request = try XCTUnwrap(sent.first)
        XCTAssertEqual([request.width, request.height], [Int(geometry.workCanvas.width), Int(geometry.workCanvas.height)])
        XCTAssertEqual(request.prompt, try ProfilePreset.styledPrompt("", style: .watercolour, task: .extend))
        XCTAssertEqual(request.seed, 5)
        XCTAssertEqual(request.steps, 4)
        let input = try extendInput(request)
        let rect = geometry.workSourceRect
        XCTAssertEqual(ExtendCanvasTests.rgba(input.reference),
                       Compositor.rgbaBuffer(of: source, width: Int(rect.width), height: Int(rect.height)),
                       "the reference is the work source")
        let pass = geometry.passes[0]
        XCTAssertEqual(ExtendCanvasTests.rgba(input.canvas),
                       ExtendCanvasTests.rgba(try XCTUnwrap(ExtendCanvas.canvas(for: pass, source: input.reference, seed: 5))))
        XCTAssertEqual(ExtendCanvasTests.grey(input.mask),
                       ExtendCanvasTests.grey(try XCTUnwrap(ExtendCanvas.mask(for: pass, ramp: 32))))

        // The saved image: the final size, the original's pixels inside the ramp untouched, red (the model) outside.
        let saved = try ImageLoader.load(url)
        XCTAssertEqual([CGFloat(saved.width), CGFloat(saved.height)], [geometry.finalSize.width, geometry.finalSize.height])
        let out = ExtendCanvasTests.rgba(saved), original = ExtendCanvasTests.rgba(source)
        let band = Int((32 / geometry.scale).rounded()) + 1, left = Int(geometry.originalRect.minX)
        for row in stride(from: 0, to: 777, by: 11) {
            let outStart = (row * saved.width + left + band) * 4, srcStart = (row * 1001 + band) * 4
            let length = (1001 - 2 * band) * 4
            XCTAssertEqual(Array(out[outStart..<(outStart + length)]), Array(original[srcStart..<(srcStart + length)]),
                           "row \(row)")
        }
        XCTAssertEqual(pixel(saved, 0, 300), [255, 0, 0, 255])
        XCTAssertEqual(pixel(saved, saved.width - 1, 300), [255, 0, 0, 255])

        let png = try pngText(url)
        XCTAssertEqual(png.description ?? "", "")
        XCTAssertTrue(png.title.contains("layout=wider"))
        XCTAssertTrue(png.title.contains("task=extend"))
        let items = await history.all()
        XCTAssertEqual(items.first?.task, .extend)
        XCTAssertEqual(items.first?.prompt, "")
        XCTAssertEqual(items.first?.layout, .wider)
        XCTAssertEqual([items.first?.width, items.first?.height], [saved.width, saved.height])
    }

    func testTheUsersTextIsKeptAndContinued() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, history) = makeRunner(fixture, engine: engine)
        let source = Self.solid(800, 600, red: 0, green: 0, blue: 1)
        _ = try await runner.run(extendRequest(.taller, prompt: "a pier at dusk", source: source)) { _ in }
        let sent = await engine.requests
        XCTAssertEqual(sent.first?.prompt,
                       "a pier at dusk, one continuous seamless image, consistent lighting, perspective and colours")
        let items = await history.all()
        XCTAssertEqual(items.first?.prompt, "a pier at dusk")
    }

    func testZoomOutRunsTwoPassesTheSecondOnTheFirstsOutput() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(.solid(red: 1, green: 0, blue: 0))
        let recorder = Recorder()
        let (runner, _) = makeRunner(fixture, engine: engine)
        let source = ExtendCanvasTests.pattern(900, 700)
        let geometry = try ExtendGeometry.plan(source: CGSize(width: 900, height: 700), layout: .zoomOut, side: 1536).get()

        let url = try await runner.run(extendRequest(.zoomOut, source: source)) { recorder.record($0) }

        let sent = await engine.requests
        XCTAssertEqual(sent.count, 2)
        let (first, second) = (geometry.passes[0], geometry.passes[1])
        XCTAssertEqual([sent[0].width, sent[0].height], [Int(first.canvas.width), Int(first.canvas.height)])
        XCTAssertEqual([sent[1].width, sent[1].height], [Int(second.canvas.width), Int(second.canvas.height)])
        let pass2 = try extendInput(sent[1])
        // Pass 2's reference is pass 1's raw output, and its canvas holds that output (red) in its source rect.
        XCTAssertEqual([pass2.reference.width, pass2.reference.height], [sent[0].width, sent[0].height])
        XCTAssertEqual(pixel(pass2.reference, 0, 0), [255, 0, 0, 255])
        XCTAssertEqual(pixel(pass2.canvas, 0, Int(second.sourceRect.minY)), [255, 0, 0, 255])
        XCTAssertEqual(pixel(pass2.canvas, Int(second.sourceRect.midX), Int(second.sourceRect.maxY) - 1), [255, 0, 0, 255])
        XCTAssertNotEqual(pixel(pass2.canvas, Int(second.sourceRect.midX), 0), [255, 0, 0, 255], "noise above")

        // Progress goes 0 → 0.5 over pass 1 and 0.5 → 1 over pass 2, never backwards.
        let progress = recorder.events.compactMap { if case let .generating(value) = $0 { return value } else { return nil } }
        XCTAssertEqual(progress, progress.sorted())
        XCTAssertTrue(progress.contains(0.5))
        XCTAssertEqual(progress.last, 1)

        let saved = try ImageLoader.load(url)
        XCTAssertEqual([CGFloat(saved.width), CGFloat(saved.height)], [geometry.finalSize.width, geometry.finalSize.height])
        let centre = CGPoint(x: geometry.originalRect.midX, y: geometry.originalRect.midY)
        XCTAssertEqual(pixel(saved, Int(centre.x), Int(centre.y)), pixel(source, 450, 350))
    }

    func testAnEmptyPromptRunsForExtendOnly() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture)
        let source = Self.solid(800, 600, red: 0, green: 1, blue: 0)
        _ = try await runner.run(extendRequest(.square, prompt: "  ", source: source)) { _ in }
        await assertJobError(.prompt(.empty)) {
            try await runner.run(JobRequest(task: .replace, style: .standard, prompt: "", source: source,
                                            strokes: [BrushStroke(points: [CGPoint(x: 400, y: 300)], radius: 50, erases: false)])) { _ in }
        }
        await assertJobError(.prompt(.empty)) {
            try await runner.run(JobRequest(task: .instruct, style: .standard, prompt: " ", source: source)) { _ in }
        }
    }

    func testRefusedWordsWithAFaceInTheImageStopBeforeTheEngine() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, history) = makeRunner(fixture, engine: engine, faces: true)
        let source = Self.solid(800, 600, red: 0, green: 1, blue: 0)
        await assertJobError(.contentRefused(.sexualContentWithPerson)) {
            try await runner.run(self.extendRequest(.wider, prompt: "the same woman, naked", source: source)) { _ in }
        }
        await assertJobError(.contentRefused(.minors)) {
            try await runner.run(self.extendRequest(.wider, prompt: "a naked child", source: source)) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
        let items = await history.all()
        XCTAssertEqual(items, [])
        XCTAssertEqual(outputFiles(fixture), [])
        // Without the words, the face changes nothing.
        _ = try await runner.run(extendRequest(.wider, prompt: "the same woman on a beach", source: source)) { _ in }
    }

    func testCancelDuringTheFirstPassSavesNothing() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(.waitForCancel)
        let (runner, history) = makeRunner(fixture, engine: engine)
        let source = Self.solid(800, 600, red: 0, green: 1, blue: 0)
        let job = Task { try await runner.run(self.extendRequest(.zoomOut, source: source)) { _ in } }
        for _ in 0..<500 where !(await engine.started) {
            try await Task.sleep(for: .milliseconds(10))
        }
        job.cancel()
        await assertJobError(.cancelled) { try await job.value }
        let sent = await engine.requests
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(outputFiles(fixture), [])
        let items = await history.all()
        XCTAssertEqual(items, [])
    }

    func testCancelBetweenThePassesSavesNothing() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, history) = makeRunner(fixture, engine: engine)
        let box = JobBox()
        let job = Task {
            try await runner.run(self.extendRequest(.zoomOut, source: Self.solid(800, 600, red: 0, green: 1, blue: 0))) {
                // The end of pass 1: cancel before pass 2 starts.
                if $0 == .generating(0.5) { box.cancel() }
            }
        }
        box.set(job)
        await assertJobError(.cancelled) { try await job.value }
        let sent = await engine.requests
        XCTAssertEqual(sent.count, 1, "pass 2 never ran")
        XCTAssertEqual(outputFiles(fixture), [])
        let items = await history.all()
        XCTAssertEqual(items, [])
    }

    /// 3000 × 1000 Zoom out fits at 1536 (first pass 1440 × 320) but not at 1024 or below (under 256 px tall).
    private static let long = CGSize(width: 3000, height: 1000)

    func testTheGuardSkipsSizesTheLayoutCantUseForASmallerModel() async throws {
        XCTAssertNoThrow(try ExtendGeometry.plan(source: Self.long, layout: .zoomOut, side: 1536).get())
        XCTAssertEqual(ExtendGeometry.availability(source: Self.long, side: 1024)[.zoomOut], .some(.canvasTooThin))
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        try install("flux2-klein-4b-q4", in: fixture)
        // bf16 at 1536 needs ≈ 20.5 GiB, at 1024 ≈ 10.8 GiB; q4 at 1536 ≈ 11.8 GiB. 12 GiB free: bf16 at 1024 would fit
        // memory but not the layout, so q4 at 1536.
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     probe: FakeProbe(physicalMemory: 64 * Self.gib, available: 12 * Self.gib))
        _ = try await runner.run(extendRequest(.zoomOut, source: Self.solid(3000, 1000, red: 0, green: 1, blue: 0))) { _ in }
        let sent = await engine.requests
        XCTAssertEqual(sent.map(\.variant.id), ["flux2-klein-4b-q4", "flux2-klein-4b-q4"])
        let geometry = try ExtendGeometry.plan(source: Self.long, layout: .zoomOut, side: 1536).get()
        XCTAssertEqual(sent.last.map { CGSize(width: $0.width, height: $0.height) }, geometry.workCanvas)
    }

    func testWhenOnlySizesTheLayoutCantUseFitInMemoryTheJobSaysMemory() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     probe: FakeProbe(physicalMemory: 64 * Self.gib, available: 11 * Self.gib))
        do {
            _ = try await runner.run(extendRequest(.zoomOut, source: Self.solid(3000, 1000, red: 0, green: 1, blue: 0))) { _ in }
            XCTFail("expected a memory error")
        } catch let JobError.memory(needed, available) {
            XCTAssertEqual(needed, 1536 * 1536 * 8000 + (Int64(3) << 30), "the cheapest size the layout can use")
            XCTAssertEqual(available, Int64(11 * Self.gib))
        }
        let started = await engine.started
        XCTAssertFalse(started)
    }

    func testALayoutThatFitsNoSizeSaysWhy() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)
        await assertJobError(.layoutUnavailable(.zoomOut, .canvasTooThin)) {
            try await runner.run(self.extendRequest(.zoomOut, source: Self.solid(2000, 200, red: 0, green: 1, blue: 0))) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
    }

    func testAnUnavailableOrMissingLayoutIsRefusedBeforeTheEngine() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)
        await assertJobError(.layoutUnavailable(.square, .alreadyThatShape)) {
            try await runner.run(self.extendRequest(.square, source: Self.solid(512, 512, red: 0, green: 1, blue: 0))) { _ in }
        }
        await assertJobError(.layoutUnavailable(nil, .alreadyThatShape)) {
            try await runner.run(self.extendRequest(nil, source: Self.solid(800, 600, red: 0, green: 1, blue: 0))) { _ in }
        }
        await assertJobError(.imageTooSmall) {
            try await runner.run(self.extendRequest(.wider, source: Self.solid(63, 63, red: 0, green: 1, blue: 0))) { _ in }
        }
        await assertJobError(.missingSource) {
            try await runner.run(JobRequest(task: .extend, style: .standard, prompt: "", layout: .wider)) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
    }

    private func pngText(_ url: URL) throws -> (description: String?, title: String) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let png = try XCTUnwrap(properties?[kCGImagePropertyPNGDictionary] as? [CFString: Any])
        return (png[kCGImagePropertyPNGDescription] as? String, try XCTUnwrap(png[kCGImagePropertyPNGTitle] as? String))
    }
}

/// Holds a running job so its own event handler can cancel it.
final class JobBox: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var job: Task<URL, Error>?
    private var cancelled = false

    func set(_ job: Task<URL, Error>) {
        let cancelNow = lock.withLock { () -> Bool in
            self.job = job
            return cancelled
        }
        if cancelNow { job.cancel() }
    }

    func cancel() {
        let job = lock.withLock { () -> Task<URL, Error>? in
            cancelled = true
            return self.job
        }
        job?.cancel()
    }
}
