import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Memory re-checks after downloads, cancelled downloads, failed history writes, unexpected errors and off-centre edits.
extension JobRunnerTests {
    private func serveFixtureFiles(_ fixture: Fixture) {
        let contents = fixture.contents
        StubProtocol.reset { request in .body(status: 200, data: contents[request.url!.lastPathComponent] ?? Data()) }
    }

    func testMemoryIsRecheckedAfterADownloadAndStepsDown() async throws {
        let fixture = try makeFixture()
        serveFixtureFiles(fixture)
        let recorder = Recorder()
        let engine = FakeEngine()
        // Plenty free before the download; afterwards only enough for bf16 at 1536.
        let probe = QueueProbe(physicalMemory: 64 * Self.gib, available: [60 * Self.gib, 24 * Self.gib])
        let (runner, _) = makeRunner(fixture, engine: engine, probe: probe, recorder: recorder)

        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { recorder.record($0) }

        // Read before the download, after it, and again after releasing the engine's loaded model.
        XCTAssertEqual(probe.reads, 3)
        let releases = await engine.releases
        XCTAssertEqual(releases, 1)
        XCTAssertTrue(recorder.events.contains(.steppedDown(to: "flux2-klein-4b-bf16@1536", from: "flux2-klein-4b-bf16@2048")))
        let sentRequests = await engine.requests
        let sent = try XCTUnwrap(sentRequests.first)
        XCTAssertEqual(sent.variant.id, "flux2-klein-4b-bf16")
        XCTAssertEqual([sent.width, sent.height], [1536, 1536])
    }

    func testMemoryRecheckAfterADownloadCanRefuse() async throws {
        let fixture = try makeFixture()
        serveFixtureFiles(fixture)
        let engine = FakeEngine()
        let probe = QueueProbe(physicalMemory: 64 * Self.gib, available: [60 * Self.gib, Self.gib])
        let (runner, history) = makeRunner(fixture, engine: engine, probe: probe)
        // Only the downloaded variant counts now: bf16 at 512 is its cheapest size.
        let needed = Int64(512 * 512) * 8000 + (Int64(3) << 30)

        await assertJobError(.memory(neededBytes: needed, availableBytes: Int64(Self.gib))) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
        XCTAssertEqual(outputFiles(fixture), [])
        let items = await history.all()
        XCTAssertEqual(items, [])
    }

    func testNoSecondMemoryReadWithoutADownload() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let probe = QueueProbe(physicalMemory: 64 * Self.gib, available: [60 * Self.gib, Self.gib])
        let (runner, _) = makeRunner(fixture, probe: probe)

        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }

        XCTAssertEqual(probe.reads, 1)
    }

    func testCancelDuringDownloadSavesNothingAndALaterRunWorks() async throws {
        let fixture = try makeFixture()
        StubProtocol.reset { _ in .stall(status: 200, data: Data()) }
        let engine = FakeEngine()
        let (runner, history) = makeRunner(fixture, engine: engine)

        let job = Task { try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in } }
        for _ in 0..<500 where StubProtocol.requests.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(StubProtocol.requests.count, 1)
        job.cancel()
        await assertJobError(.cancelled) { try await job.value }
        let started = await engine.started
        XCTAssertFalse(started)
        XCTAssertEqual(outputFiles(fixture), [])
        let none = await history.all()
        XCTAssertEqual(none, [])

        serveFixtureFiles(fixture)
        let url = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testFailedHistoryWriteKeepsTheSavedImage() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        // The history's folder is a regular file, so the history can't be written.
        let blocker = fixture.historyFile.deletingLastPathComponent().appendingPathComponent("blocker")
        try Data("x".utf8).write(to: blocker)
        let (runner, history) = makeRunner(fixture, historyFile: blocker.appendingPathComponent("history.json"))

        let result = try await runner.result(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }

        // The image is the user's work: it stays, and the job reports that history missed it.
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.file.path))
        XCTAssertEqual(outputFiles(fixture), [result.file.lastPathComponent])
        XCTAssertEqual(result.historyProblem, .notAdded)
        let items = await history.all()
        XCTAssertEqual(items, [])
    }

    func testReadOnlyHistoryKeepsTheImageAndNamesTheFile() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        // A corrupt history in a read-only folder can't be moved aside, so the store is read-only for the session.
        let folder = fixture.historyFile.deletingLastPathComponent().appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("history.json")
        try Data("{ not json".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let (runner, _) = makeRunner(fixture, historyFile: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)

        let result = try await runner.result(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }

        XCTAssertTrue(FileManager.default.fileExists(atPath: result.file.path))
        XCTAssertEqual(result.historyProblem, .readOnly(file))
    }

    func testUncheckedModelsAreCheckedBeforeTheJobWithoutADownload() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture, unchecked: true)
        let recorder = Recorder()
        let (runner, _) = makeRunner(fixture, recorder: recorder)

        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { recorder.record($0) }

        XCTAssertEqual(recorder.events.first, .checking(0))
        let done = try XCTUnwrap(recorder.events.lastIndex(of: .checking(1)))
        XCTAssertEqual(recorder.events[done + 1], .generating(0),
                       "the finished check gives way to the job's next phase instead of staying up through the load")
        XCTAssertEqual(recorder.confirmations, [], "files that verify aren't downloaded")
        let variant = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-bf16"))
        XCTAssertTrue(fixture.store.isInstalled(variant, in: fixture.catalog))
    }

    func testAModelThatFailsItsCheckIsOfferedForDownload() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture, unchecked: true)
        let component = try XCTUnwrap(fixture.catalog.components.first { $0.id == "c-flux2-klein-4b-bf16" })
        let file = try XCTUnwrap(component.files.first)
        let url = fixture.store.directory(for: component).appendingPathComponent(file.installRelativePath)
        try DownloadFixtures.bytes(Int(file.size), seed: 200).write(to: url)
        let recorder = Recorder()
        let (runner, _) = makeRunner(fixture, recorder: recorder, confirm: false)

        await assertJobError(.downloadDeclined) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { recorder.record($0) }
        }
        XCTAssertEqual(recorder.confirmations, ["flux2-klein-4b-bf16"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "a file that fails its check isn't deleted")
    }

    func testUnexpectedDownloaderErrorIsAJobError() async throws {
        let fixture = try makeFixture()
        serveFixtureFiles(fixture)
        // The models root is a regular file: creating a model folder fails with a file system error.
        try FileManager.default.createDirectory(at: fixture.store.root.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: fixture.store.root)
        let (runner, _) = makeRunner(fixture)

        do {
            _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
            XCTFail("Expected a download error")
        } catch {
            guard case .download(.network) = error as? JobError else { return XCTFail("Expected .download(.network), got \(error)") }
        }
    }

    func testReplaceOffCentreTouchesOnlyTheMaskedArea() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(.solid(red: 1, green: 0, blue: 0))
        let (runner, _) = makeRunner(fixture, engine: engine)
        // Top half blue, bottom half green (CoreGraphics' y points up, so the top half is y ≥ 1000).
        let ctx = ImageFixtures.rgbContext(width: 3000, height: 2000)
        ctx.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 3000, height: 1000))
        ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 1000, width: 3000, height: 1000))
        let source = try XCTUnwrap(ctx.makeImage())
        let stroke = BrushStroke(points: [CGPoint(x: 500, y: 400)], radius: 100, erases: false)

        let url = try await runner.run(JobRequest(task: .replace, style: .standard, prompt: "a boat", source: source,
                                                  strokes: [stroke], seed: 3)) { _ in }

        let saved = try ImageLoader.load(url)
        XCTAssertEqual([saved.width, saved.height], [3000, 2000])
        XCTAssertEqual(pixel(saved, 500, 400), [255, 0, 0, 255])
        XCTAssertEqual(pixel(saved, 500, 1600), [0, 255, 0, 255])
        XCTAssertEqual(pixel(saved, 2500, 400), [0, 0, 255, 255])

        let mask = try Mask.render([stroke], size: CGSize(width: 3000, height: 2000))
        let crop = Compositor.cropRect(maskBounds: try XCTUnwrap(Mask.bounds(of: mask)), imageSize: CGSize(width: 3000, height: 2000))
        let sentRequests = await engine.requests
        let sent = try XCTUnwrap(sentRequests.first)
        guard case let .inpaint(image, sentMask) = sent.input else { return XCTFail("Expected an inpaint input") }
        let lastX = image.width - 1, lastY = image.height - 1
        for (col, row) in [(0, 0), (lastX, 0), (0, lastY), (lastX, lastY), (image.width / 2, image.height / 2)] {
            XCTAssertEqual(pixel(image, col, row), [0, 0, 255, 255], "crop pixel \(col),\(row)")
        }
        let scaleX = CGFloat(sentMask.width) / crop.width, scaleY = CGFloat(sentMask.height) / crop.height
        let centreX = Int((500 - crop.minX) * scaleX), centreY = Int((400 - crop.minY) * scaleY)
        XCTAssertEqual(pixel(sentMask, centreX, centreY)[0], 255)
        for (col, row) in [(0, 0), (sentMask.width - 1, 0), (0, sentMask.height - 1), (sentMask.width - 1, sentMask.height - 1)] {
            XCTAssertEqual(pixel(sentMask, col, row)[0], 0, "mask corner \(col),\(row)")
        }
    }

    // MARK: - Hardening

    func testAHigherTierThanThisMacHasStillStepsDownWhenMemoryIsLow() async throws {
        let fixture = try makeFixture()
        for id in Self.variantIDs { try install(id, in: fixture) }
        let recorder = Recorder()
        let engine = FakeEngine()
        // A 16 GiB Mac (small tier) told to work like an xlarge one, with 8 GiB free: bf16 at 2048 needs about 37 GB.
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     probe: FakeProbe(physicalMemory: 16 * Self.gib, available: 8 * Self.gib),
                                     recorder: recorder, chosenTier: .xlarge)

        _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { recorder.record($0) }

        XCTAssertTrue(recorder.events.contains(.steppedDown(to: "flux2-klein-4b-bf16@768", from: "flux2-klein-4b-bf16@2048")))
        let sentRequests = await engine.requests
        let sent = try XCTUnwrap(sentRequests.first)
        XCTAssertFalse(sent.variant.id == "flux2-klein-4b-bf16" && sent.width == 2048)
        XCTAssertEqual([sent.width, sent.height], [768, 768])
    }

    func testAHigherTierThanThisMacHasRefusesWhenNothingFits() async throws {
        let fixture = try makeFixture()
        for id in Self.variantIDs { try install(id, in: fixture) }
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     probe: FakeProbe(physicalMemory: 16 * Self.gib, available: Self.gib), chosenTier: .xlarge)
        let needed = Int64(512 * 512) * 4000 + (Int64(3) << 30)
        await assertJobError(.memory(neededBytes: needed, availableBytes: Int64(Self.gib))) {
            try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
    }

    func testASmallReplaceIsScaledUpForTheModelAndSavedAtItsOwnSize() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(.solid(red: 1, green: 1, blue: 1))
        let (runner, _) = makeRunner(fixture, engine: engine)
        let source = Self.solid(200, 150, red: 0, green: 0, blue: 0)
        let stroke = BrushStroke(points: [CGPoint(x: 100, y: 75)], radius: 30, erases: false)

        let url = try await runner.run(JobRequest(task: .replace, style: .standard, prompt: "a lamp", source: source,
                                                  strokes: [stroke], seed: 1)) { _ in }

        let sentRequests = await engine.requests
        let sent = try XCTUnwrap(sentRequests.first)
        XCTAssertGreaterThanOrEqual(min(sent.width, sent.height), 256)
        XCTAssertEqual(sent.width % 16, 0)
        XCTAssertEqual(sent.height % 16, 0)
        let saved = try ImageLoader.load(url)
        XCTAssertEqual([saved.width, saved.height], [200, 150])
        XCTAssertEqual(pixel(saved, 100, 75), [255, 255, 255, 255], "the patch is blended in")
        XCTAssertEqual(pixel(saved, 2, 2), [0, 0, 0, 255])
    }

    func testASmallInstructIsGeneratedAndSavedScaledUp() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)
        let url = try await runner.run(JobRequest(task: .instruct, style: .art, prompt: "make it night",
                                                  source: Self.solid(120, 80, red: 0, green: 1, blue: 0))) { _ in }
        let sentRequests = await engine.requests
        let sent = try XCTUnwrap(sentRequests.first)
        XCTAssertGreaterThanOrEqual(min(sent.width, sent.height), 256)
        let saved = try ImageLoader.load(url)
        XCTAssertEqual([saved.width, saved.height], [sent.width, sent.height])
    }

    func testASourceUnder64PixelsIsRefusedBeforeTheEngineRuns() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, history) = makeRunner(fixture, engine: engine)
        await assertJobError(.imageTooSmall) {
            try await runner.run(JobRequest(task: .instruct, style: .art, prompt: "make it night",
                                            source: Self.solid(50, 50, red: 0, green: 1, blue: 0))) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
        let items = await history.all()
        XCTAssertTrue(items.isEmpty)
        XCTAssertEqual(outputFiles(fixture), [])
    }

    func testAnAreaTooLongAndThinForTheModelIsRefusedBeforeTheEngineRuns() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)
        // A 4000 × 64 strip: scaled up to 256 px high for the model it would be 16000 px wide, over the pixel budget.
        let stroke = BrushStroke(points: [CGPoint(x: 0, y: 32), CGPoint(x: 4000, y: 32)], radius: 20, erases: false)
        await assertJobError(.areaTooThin) {
            try await runner.run(JobRequest(task: .replace, style: .standard, prompt: "a fence",
                                            source: Self.solid(4000, 64, red: 0, green: 1, blue: 0), strokes: [stroke])) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
    }

    func testPixelArtJobIsCancelledWithoutSavingAnything() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let gate = Gate()
        let (runner, history) = makeRunner(fixture, engine: FakeEngine(.holdUntil(gate)))
        let task = Task { try await runner.run(JobRequest(task: .create, style: .pixelArt, prompt: "a cat")) { _ in } }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        await gate.open()
        do {
            _ = try await task.value
            XCTFail("expected a cancelled job")
        } catch {
            XCTAssertEqual(error as? JobError, .cancelled)
        }
        let items = await history.all()
        XCTAssertTrue(items.isEmpty)
        XCTAssertEqual(outputFiles(fixture), [])
    }
}
