import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import ImagenCore

/// Create with reference images: their own memory kind, scaling, content limits and history copies.
extension JobRunnerTests {
    private func references(_ count: Int, width: Int = 1024, height: Int = 1024) -> [CGImage] {
        (0..<count).map { JobRunnerTests.solid(width, height, red: 0, green: CGFloat($0) / 3, blue: 1) }
    }

    /// Extra large tier, reference work: with no peak at 1536 the job makes 1024 and says it is the model's largest size,
    /// not that memory was short.
    func testAnUnmeasuredSizeIsTheLargestSizeNotAStepDown() async throws {
        let fixture = try makeFixture(referenceSides: [512, 768, 1024])
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let recorder = Recorder()
        let (runner, _) = makeRunner(fixture, engine: engine)

        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "the cat from image 1",
                                            references: references(1))) { recorder.record($0) }

        XCTAssertTrue(recorder.events.contains(.largestSize(side: 1024)), "\(recorder.events)")
        XCTAssertFalse(recorder.events.contains { if case .steppedDown = $0 { return true } else { return false } })
        let sent = await engine.requests
        XCTAssertEqual(sent.map { [$0.width, $0.height] }, [[1024, 1024]])
        let releases = await engine.releases
        XCTAssertEqual(releases, 0, "not a memory shortage, so the loaded model stays")
    }

    func testReferencesReachTheEngineScaledAndAsTheirOwnWorkKind() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, history) = makeRunner(fixture, engine: engine, faces: false)

        let request = JobRequest(task: .create, style: .standard, prompt: "the woman from image 1 in a garden",
                                 references: references(2, width: 2000, height: 1000), seed: 3)
        XCTAssertEqual(request.workKind, .reference)
        let url = try await runner.run(request) { _ in }

        let sentValue = await engine.requests.first

        let sent = try XCTUnwrap(sentValue)
        guard case let .reference(images) = sent.input else { return XCTFail("Expected a reference input, got \(sent.input)") }
        XCTAssertEqual(images.count, 2)
        for image in images {
            XCTAssertLessThanOrEqual(image.width * image.height, ReferenceScaling.maxPixels)
            XCTAssertEqual(Double(image.width) / Double(image.height), 2, accuracy: 0.1)
        }
        // Extra large tier: references work at 1536 at most.
        XCTAssertEqual([sent.width, sent.height], [1536, 1536])

        let itemValue = await history.all().first

        let item = try XCTUnwrap(itemValue)
        XCTAssertEqual(item.references.count, 2)
        for name in item.references {
            let file = try XCTUnwrap(history.referenceURL(name))
            let copy = try ImageLoader.load(file)
            XCTAssertLessThanOrEqual(copy.width * copy.height, ReferenceScaling.maxPixels)
        }
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let png = try XCTUnwrap(properties?[kCGImagePropertyPNGDictionary] as? [CFString: Any])
        let title = try XCTUnwrap(png[kCGImagePropertyPNGTitle] as? String)
        XCTAssertTrue(title.split(separator: "\n").contains("references=2"))
    }

    func testReferencesWithALetteringStyleStayAt1024() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, faces: false)
        _ = try await runner.run(JobRequest(task: .create, style: .text, prompt: "\"OPEN\" on the sign in image 1",
                                            references: references(1))) { _ in }
        let sentValue = await engine.requests.first
        let sent = try XCTUnwrap(sentValue)
        XCTAssertEqual([sent.width, sent.height], [1024, 1024])
    }

    func testMoreThanThreeReferencesAreRefusedBeforeTheEngine() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, faces: false)
        await assertJobError(.tooManyReferences(max: 3)) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat",
                                            references: self.references(4, width: 64, height: 64))) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
    }

    func testNudityWithAFaceInAReferenceIsRefusedBeforeTheEngine() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, history) = makeRunner(fixture, engine: engine, faces: true)
        await assertJobError(.contentRefused(.sexualContentWithPerson)) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "the person in image 1, naked",
                                            references: self.references(1, width: 64, height: 64))) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
        let items = await history.all()
        XCTAssertEqual(items, [])
        XCTAssertEqual(outputFiles(fixture), [])
    }

    /// The real face detector, on a portrait: an explicit prompt is refused, a borderline one isn't.
    func testTheFaceDetectorStopsANudePromptWithAPortrait() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let history = HistoryStore(file: fixture.historyFile)
        let runner = JobRunner(catalog: fixture.catalog, memory: FakeProbe(physicalMemory: 64 * JobRunnerTests.gib,
                                                                         available: 60 * JobRunnerTests.gib),
                               chosenTier: nil, store: fixture.store, engine: engine,
                               upscaler: FakeUpscaleEngine(), segmenter: FakeSegmentEngine(), outputFolder: fixture.output,
                               history: history)
        let portrait = try ReferenceImageTests.portrait()
        do {
            _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "the woman from image 1, nude",
                                                references: [portrait])) { _ in }
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertEqual(error as? JobError, .contentRefused(.sexualContentWithPerson))
        }
        let started = await engine.started
        XCTAssertFalse(started)
        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "the woman from image 1 at the beach",
                                            references: [portrait])) { _ in }
    }

    func testBorderlineWordsWithAFaceAreAllowed() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture, faces: true)
        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "the woman from image 1 in a swimsuit at the beach",
                                            references: references(1, width: 64, height: 64))) { _ in }
    }

    func testNudityWithoutAFaceIsLeftToTheModel() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture, faces: false)
        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a nude marble statue like image 1",
                                            references: references(1, width: 64, height: 64))) { _ in }
    }

    func testMinorsWithSexualWordsAreRefusedWithoutReferences() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, faces: false)
        await assertJobError(.contentRefused(.minors)) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a sexy schoolgirl")) { _ in }
        }
        await assertJobError(.contentRefused(.minors)) {
            try await runner.run(JobRequest(task: .instruct, style: .standard, prompt: "make the child naked",
                                            source: JobRunnerTests.solid(256, 256, red: 1, green: 1, blue: 1))) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
    }

    func testReferencesAreGuardedWithReferencePeaks() async throws {
        // Reference peaks above what is free at 1536 and 1024 on bf16 step the job down to 768, though create would
        // fit at 1536.
        let fixture = try makeFixture(referenceExtra: 20 << 30)
        try install("flux2-klein-4b-bf16", in: fixture)
        let bf16 = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-bf16"))
        let free = UInt64(try bf16.requirePeak(kind: .reference, side: 768)) + (3 << 30)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     probe: FakeProbe(physicalMemory: 64 * JobRunnerTests.gib, available: free),
                                     faces: false)
        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat like image 1",
                                            references: references(1, width: 64, height: 64))) { _ in }
        let sentValue = await engine.requests.first
        let sent = try XCTUnwrap(sentValue)
        XCTAssertEqual(sent.width, 768)
    }

    func testAnImprovedPromptKeepsTheOriginalInTheHistory() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, history) = makeRunner(fixture, faces: false)
        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a red barn at dusk, warm light",
                                            originalPrompt: "a red barn")) { _ in }
        let itemValue = await history.all().first
        let item = try XCTUnwrap(itemValue)
        XCTAssertEqual(item.prompt, "a red barn at dusk, warm light")
        XCTAssertEqual(item.originalPrompt, "a red barn")
        XCTAssertEqual(item.references, [])
    }

    func testComicStylesWithReferencesAskForNoSpeechBubbles() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, faces: false)
        _ = try await runner.run(JobRequest(task: .create, style: .mangaAnime, prompt: "the man in image 1",
                                            references: references(1, width: 64, height: 64))) { _ in }
        let sentValue = await engine.requests.first
        let sent = try XCTUnwrap(sentValue)
        XCTAssertTrue(sent.prompt.contains(ProfilePreset.noLetteringWithReferences))
    }

    /// The face rule covers the opened image in every edit too (Replace, Remove, Instruct).
    func testNudityWithAFaceInTheEditedImageIsRefused() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, faces: true)
        let source = JobRunnerTests.solid(256, 256, red: 1, green: 1, blue: 1)
        let strokes = [BrushStroke(points: [CGPoint(x: 128, y: 128)], radius: 40, erases: false)]
        await assertJobError(.contentRefused(.sexualContentWithPerson)) {
            try await runner.run(JobRequest(task: .replace, style: .standard, prompt: "a naked body", source: source,
                                            strokes: strokes)) { _ in }
        }
        await assertJobError(.contentRefused(.sexualContentWithPerson)) {
            try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "", source: source,
                                            strokes: strokes, removeTarget: "her clothes, nude")) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
    }

    /// The real detector on a portrait opened in Edit by instruction.
    func testTheFaceDetectorStopsANudeInstructionOnAPortrait() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let history = HistoryStore(file: fixture.historyFile)
        let runner = JobRunner(catalog: fixture.catalog, memory: FakeProbe(physicalMemory: 64 * JobRunnerTests.gib,
                                                                         available: 60 * JobRunnerTests.gib),
                               chosenTier: nil, store: fixture.store, engine: engine,
                               upscaler: FakeUpscaleEngine(), segmenter: FakeSegmentEngine(), outputFolder: fixture.output,
                               history: history)
        let portrait = try ReferenceImageTests.portrait()
        do {
            _ = try await runner.run(JobRequest(task: .instruct, style: .standard, prompt: "make her naked",
                                                source: portrait)) { _ in }
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertEqual(error as? JobError, .contentRefused(.sexualContentWithPerson))
        }
        let started = await engine.started
        XCTAssertFalse(started)
        _ = try await runner.run(JobRequest(task: .instruct, style: .standard, prompt: "make it night",
                                            source: portrait)) { _ in }
    }
}
