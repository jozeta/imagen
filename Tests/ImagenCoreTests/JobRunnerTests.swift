import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import ImagenCore

final class JobRunnerTests: XCTestCase {
    let centreStroke = BrushStroke(points: [CGPoint(x: 1500, y: 1000)], radius: 100, erases: false)

    func testCreateSavesImageAndHistory() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let recorder = Recorder()
        let (runner, history) = makeRunner(fixture, engine: engine)

        let request = JobRequest(task: .create, style: .standard, prompt: "a red barn", aspect: .landscape, seed: 7)
        let url = try await runner.run(request) { recorder.record($0) }

        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let saved = try ImageLoader.load(url)
        let expected = AspectRatio.landscape.size(side: 2048)
        XCTAssertEqual(saved.width, expected.width)
        XCTAssertEqual(saved.height, expected.height)

        let sent = await engine.requests
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.variant.id, "flux2-klein-4b-bf16")
        XCTAssertEqual(sent.first?.seed, 7)
        XCTAssertEqual(sent.first?.steps, 4)
        XCTAssertEqual(sent.first?.modelDirectory, fixture.store.root)
        XCTAssertEqual(sent.first?.prompt, try ProfilePreset.styledPrompt("a red barn", style: .standard, task: .create))

        let items = await history.all()
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.variantID, "flux2-klein-4b-bf16")
        XCTAssertEqual(item.file, url)
        XCTAssertEqual(item.prompt, "a red barn")
        XCTAssertEqual(item.seed, 7)
        XCTAssertEqual(item.task, .create)
        XCTAssertEqual(item.style, .standard)
        XCTAssertEqual([item.width, item.height], [expected.width, expected.height])

        // The PNG carries the user's text, not the styled prompt, and the job's settings.
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let png = try XCTUnwrap(properties?[kCGImagePropertyPNGDictionary] as? [CFString: Any])
        XCTAssertEqual(png[kCGImagePropertyPNGDescription] as? String, "a red barn")
        let title = try XCTUnwrap(png[kCGImagePropertyPNGTitle] as? String)
        XCTAssertEqual(title.split(separator: "\n").map(String.init), [
            "seed=7", "size=\(expected.width)x\(expected.height)", "style=Photo / Standard", "task=create",
            "variant=flux2-klein-4b-bf16",
        ])

        XCTAssertEqual(recorder.events.last, .finished(url))
        XCTAssertTrue(recorder.events.contains(.generating(1)))
    }

    func testReplaceKeepsOriginalSize() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(.solid(red: 1, green: 0, blue: 0))
        let (runner, _) = makeRunner(fixture, engine: engine)
        let source = Self.solid(3000, 2000, red: 0, green: 0, blue: 1)

        let request = JobRequest(task: .replace, style: .standard, prompt: "a small wooden boat", source: source,
                                 strokes: [centreStroke], seed: 1)
        let url = try await runner.run(request) { _ in }

        let saved = try ImageLoader.load(url)
        XCTAssertEqual(saved.width, 3000)
        XCTAssertEqual(saved.height, 2000)
        XCTAssertEqual(pixel(saved, 10, 10), pixel(source, 10, 10))
        XCTAssertEqual(pixel(saved, 2999, 1999), pixel(source, 2999, 1999))
        XCTAssertEqual(pixel(saved, 1500, 1000), [255, 0, 0, 255])

        // The engine saw the crop around the mask, scaled to the model size, with the mask cropped and scaled alike.
        let sentRequests = await engine.requests
        let sent = try XCTUnwrap(sentRequests.first)
        let mask = try Mask.render([centreStroke], size: CGSize(width: 3000, height: 2000))
        let crop = Compositor.cropRect(maskBounds: try XCTUnwrap(Mask.bounds(of: mask)), imageSize: CGSize(width: 3000, height: 2000))
        let size = Compositor.modelSize(for: crop.size, side: 1536)
        XCTAssertEqual(sent.width, Int(size.width))
        XCTAssertEqual(sent.height, Int(size.height))
        guard case let .inpaint(image, sentMask) = sent.input else { return XCTFail("Expected an inpaint input") }
        XCTAssertEqual([image.width, image.height], [sent.width, sent.height])
        XCTAssertEqual([sentMask.width, sentMask.height], [sent.width, sent.height])
        XCTAssertEqual(pixel(sentMask, sent.width / 2, sent.height / 2)[0], 255)
        XCTAssertEqual(pixel(sentMask, 0, 0)[0], 0)
    }

    func testInstructScalesTheWholeImageToTheBudget() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)
        let source = Self.solid(3000, 2000, red: 0, green: 1, blue: 0)

        let request = JobRequest(task: .instruct, style: .art, prompt: "make it night", source: source)
        let url = try await runner.run(request) { _ in }

        let size = Compositor.modelSize(for: CGSize(width: 3000, height: 2000), side: 1536)
        let sentRequests = await engine.requests
        let sent = try XCTUnwrap(sentRequests.first)
        XCTAssertEqual([sent.width, sent.height], [Int(size.width), Int(size.height)])
        guard case let .instruct(image) = sent.input else { return XCTFail("Expected an instruct input") }
        XCTAssertEqual([image.width, image.height], [sent.width, sent.height])
        let saved = try ImageLoader.load(url)
        XCTAssertEqual([saved.width, saved.height], [sent.width, sent.height])
    }

    func testEditWithoutSourceFails() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture)
        await assertJobError(.missingSource) {
            try await runner.run(JobRequest(task: .replace, style: .standard, prompt: "a boat", strokes: [self.centreStroke])) { _ in }
        }
    }

    func testEmptyMaskFails() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture)
        let source = Self.solid(300, 200, red: 0, green: 1, blue: 0)
        await assertJobError(.mask(.empty)) {
            try await runner.run(JobRequest(task: .replace, style: .standard, prompt: "a boat", source: source)) { _ in }
        }
    }

    func testEmptyPromptFails() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture)
        await assertJobError(.prompt(.empty)) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "   ")) { _ in }
        }
    }

    func testAJobWithoutAnInstalledModelIsModelMissingAndTouchesNoNetwork() async throws {
        let fixture = try makeFixture()
        StubProtocol.reset { _ in .body(status: 500, data: Data()) }
        let recorder = Recorder()
        let engine = FakeEngine()
        let (runner, history) = makeRunner(fixture, engine: engine)

        await assertJobError(.modelMissing) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { recorder.record($0) }
        }
        XCTAssertEqual(StubProtocol.requests.count, 0)
        XCTAssertEqual(recorder.events, [])
        let started = await engine.started
        XCTAssertFalse(started)
        let items = await history.all()
        XCTAssertEqual(items, [])
        XCTAssertEqual(outputFiles(fixture), [])
    }

    func testOnlyInstalledModelsAreFallbacks() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let available = Int64(Self.gib)
        let (runner, _) = makeRunner(fixture, probe: FakeProbe(physicalMemory: 64 * Self.gib, available: UInt64(available)))
        // q4 isn't installed, so the cheapest option is bf16 at 512: 512² × 8000 B + 3 GiB headroom.
        let needed = Int64(512 * 512) * 8000 + (Int64(3) << 30)
        await assertJobError(.memory(neededBytes: needed, availableBytes: available)) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
        }
    }

    func testAJobUsesTheBestInstalledModelBelowTheTiers() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)

        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }

        let sent = await engine.requests
        XCTAssertEqual(sent.first?.variant.id, "flux2-klein-4b-q8")
        XCTAssertEqual(sent.first?.width, 2048, "the work size still follows the tier")
    }

    func testSteppedDownEventEmitted() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let recorder = Recorder()
        let engine = FakeEngine()
        // bf16 at 2048 needs 2048² × 8000 B + 3 GiB ≈ 36.8 GB; at 1536 ≈ 22.1 GB: 24 GiB free fits only 1536.
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     probe: FakeProbe(physicalMemory: 64 * Self.gib, available: 24 * Self.gib))

        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { recorder.record($0) }

        XCTAssertTrue(recorder.events.contains(.steppedDown(to: "flux2-klein-4b-bf16@1536", from: "flux2-klein-4b-bf16@2048")))
        let sentRequests = await engine.requests
        let sent = try XCTUnwrap(sentRequests.first)
        XCTAssertEqual([sent.width, sent.height], [1536, 1536])
    }

    func testMemoryRefusal() async throws {
        let fixture = try makeFixture()
        for id in Self.variantIDs { try install(id, in: fixture) }
        let available = Int64(Self.gib)
        let (runner, _) = makeRunner(fixture, probe: FakeProbe(physicalMemory: 64 * Self.gib, available: UInt64(available)))
        // The cheapest installed option is q4 at 512: 512² × 4000 B + 3 GiB headroom.
        let needed = Int64(512 * 512) * 4000 + (Int64(3) << 30)
        await assertJobError(.memory(neededBytes: needed, availableBytes: available)) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
        }
    }

    func testUnmeasuredSizeIsUnavailable() async throws {
        let fixture = try makeFixture(peaks: false)
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture)
        await assertJobError(.sizeUnavailable) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
        }
    }

    func testUnsupportedMac() async throws {
        let fixture = try makeFixture()
        let (runner, _) = makeRunner(fixture, probe: FakeProbe(physicalMemory: 8 * Self.gib, available: 6 * Self.gib))
        await assertJobError(.selection(.unsupportedMac)) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
        }
    }

    func testCancelSavesNothing() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(.waitForCancel)
        let (runner, history) = makeRunner(fixture, engine: engine)

        let job = Task { try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in } }
        for _ in 0..<500 where !(await engine.started) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let started = await engine.started
        XCTAssertTrue(started)
        job.cancel()
        await assertJobError(.cancelled) { try await job.value }

        XCTAssertEqual(outputFiles(fixture), [])
        let items = await history.all()
        XCTAssertEqual(items, [])
    }

    func testEngineErrorSurfaces() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, history) = makeRunner(fixture, engine: FakeEngine(.fail(.boom)))
        await assertJobError(.engine("boom")) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
        }
        XCTAssertEqual(outputFiles(fixture), [])
        let items = await history.all()
        XCTAssertEqual(items, [])
    }

    /// The engine found a model file missing (deleted after the job's check): the studio's "download it again" message.
    func testMissingModelFilesInTheEngineAreAMissingModel() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture, engine: FakeEngine(.fail(.modelFilesMissing)))
        await assertJobError(.modelMissing) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
        }
    }
}

/// Instruct and Remove targets.
extension JobRunnerTests {
    /// Remove takes no text: the brushed area is named on this Mac and the crop is edited by "remove the <name>".
    func testRemoveNamesWhatWasBrushedAndEditsTheCropByInstruction() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let named = NamedAreas(answer: "lamp post")
        let (runner, history) = makeRunner(fixture, engine: engine, objectNamer: named.name)
        let source = Self.solid(3000, 2000, red: 0, green: 1, blue: 0)

        let request = JobRequest(task: .remove, style: .standard, prompt: "", source: source, strokes: [centreStroke])
        let url = try await runner.run(request) { _ in }

        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let sentRequests = await engine.requests
        let sent = try XCTUnwrap(sentRequests.first)
        XCTAssertEqual(sent.prompt, "remove the lamp post")
        guard case .instruct = sent.input else { return XCTFail("Expected an instruct input") }
        // The classifier saw the brushed area (200 px across) with a little around it, not the whole image.
        let seen = try XCTUnwrap(named.sizes.first)
        XCTAssertEqual(seen.width, 240, accuracy: 4)
        XCTAssertEqual(seen.height, 240, accuracy: 4)
        let items = await history.all()
        XCTAssertEqual(items.first?.task, .remove)
    }

    /// The name the job adds is checked by the content limits like typed text.
    func testANameTheLimitsRefuseStopsRemove() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, faces: true, objectNamer: NamedAreas(answer: "nude").name)

        do {
            _ = try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "",
                                                source: Self.solid(3000, 2000, red: 0, green: 1, blue: 0),
                                                strokes: [centreStroke])) { _ in }
            XCTFail("expected the content limits to refuse")
        } catch JobError.contentRefused {}
        let started = await engine.started
        XCTAssertFalse(started)
    }

    func testNothingNamedOverAFaceRemovesThePerson() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, faces: true, objectNamer: NamedAreas(answer: nil).name)

        _ = try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "",
                                            source: Self.solid(3000, 2000, red: 0, green: 1, blue: 0),
                                            strokes: [centreStroke])) { _ in }

        let sentRequests = await engine.requests
        XCTAssertEqual(try XCTUnwrap(sentRequests.first).prompt, "remove the person")
    }

    func testRemoveWithNothingNamedRemovesTheObject() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, objectNamer: NamedAreas(answer: nil).name)

        _ = try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "ignored",
                                            source: Self.solid(3000, 2000, red: 0, green: 1, blue: 0),
                                            strokes: [centreStroke])) { _ in }

        let sentRequests = await engine.requests
        XCTAssertEqual(try XCTUnwrap(sentRequests.first).prompt, "remove the object")
    }

    /// Replace changes nothing outside the brush: the seam is softened inside it.
    func testReplaceLeavesEverythingOutsideTheBrushAlone() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture, engine: FakeEngine(.solid(red: 1, green: 0, blue: 0)))
        let source = Self.solid(3000, 2000, red: 0, green: 0, blue: 1)

        let url = try await runner.run(JobRequest(task: .replace, style: .standard, prompt: "a boat", source: source,
                                                  strokes: [centreStroke], seed: 1)) { _ in }

        let saved = try ImageLoader.load(url)
        XCTAssertEqual(pixel(saved, 1500 + 102, 1000), pixel(source, 10, 10), "just outside the brush")
        XCTAssertEqual(pixel(saved, 1500, 1000), [255, 0, 0, 255])
        XCTAssertNotEqual(pixel(saved, 1500 + 98, 1000), [255, 0, 0, 255], "softened just inside")
    }

    /// The model's colour drift around the brush is taken out of what it drew inside it.
    func testReplaceTakesOutTheModelsColourDrift() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        // The model draws the whole crop ten levels too dark.
        let (runner, _) = makeRunner(fixture, engine: FakeEngine(.solid(red: 0, green: 0, blue: 245.0 / 255)))
        let source = Self.solid(3000, 2000, red: 0, green: 0, blue: 1)

        let url = try await runner.run(JobRequest(task: .replace, style: .standard, prompt: "a boat", source: source,
                                                  strokes: [centreStroke], seed: 1)) { _ in }

        XCTAssertEqual(pixel(try ImageLoader.load(url), 1500, 1000)[2], 255, accuracy: 1)
    }

    /// Remove reaches a little past the brush, so no outline of the object is left at its edge.
    func testRemoveReachesALittlePastTheBrush() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture, engine: FakeEngine(.solid(red: 1, green: 0, blue: 0)))
        let source = Self.solid(3000, 2000, red: 0, green: 0, blue: 1)

        let url = try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "", source: source,
                                                  strokes: [centreStroke], seed: 1)) { _ in }

        let saved = try ImageLoader.load(url)
        let edge = pixel(saved, 1500 + 100, 1000)
        XCTAssertGreaterThanOrEqual(edge[0], 250, "the brush's edge fully replaced")
        XCTAssertLessThanOrEqual(edge[2], 5)
        XCTAssertEqual(pixel(saved, 1500 + 160, 1000), pixel(source, 10, 10))
    }

    func testInstructIgnoresARemoveTarget() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)
        let source = Self.solid(300, 200, red: 0, green: 1, blue: 0)

        _ = try await runner.run(JobRequest(task: .instruct, style: .standard, prompt: "make it night", source: source,
                                            removeTarget: "bench")) { _ in }

        let sentRequests = await engine.requests
        XCTAssertTrue(try XCTUnwrap(sentRequests.first).prompt.hasPrefix("make it night"))
    }
}
