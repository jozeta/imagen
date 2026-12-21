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

        XCTAssertEqual(probe.reads, 2)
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

    func testFailedHistoryWriteRemovesTheSavedImage() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        // The history's folder is a regular file, so the history can't be written.
        let blocker = fixture.historyFile.deletingLastPathComponent().appendingPathComponent("blocker")
        try Data("x".utf8).write(to: blocker)
        let (runner, history) = makeRunner(fixture, historyFile: blocker.appendingPathComponent("history.json"))

        do {
            _ = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a cat")) { _ in }
            XCTFail("Expected a save error")
        } catch {
            guard case .save = error as? JobError else { return XCTFail("Expected .save, got \(error)") }
        }
        XCTAssertEqual(outputFiles(fixture), [])
        let items = await history.all()
        XCTAssertEqual(items, [])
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
}
