import CoreGraphics
import XCTest
@testable import ImagenCore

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
        // The namer got the brushed area's bounds (200 px across, around the centre).
        let seen = try XCTUnwrap(named.areas.first)
        XCTAssertEqual(seen.width, 200, accuracy: 4)
        XCTAssertEqual(seen.midX, 1500, accuracy: 4)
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

    /// A small Remove fades out before the crop's edge: no straight cut where the crop ends.
    func testASmallRemoveFadesOutInsideItsCrop() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let source = Self.solid(3000, 2000, red: 0, green: 0, blue: 1)
        for (radius, centre) in [(8, 1500), (12, 1507), (20, 1500), (20, 1511), (30, 1503)] {
            let (runner, _) = makeRunner(fixture, engine: FakeEngine(.solid(red: 1, green: 0, blue: 0)))
            let small = BrushStroke(points: [CGPoint(x: centre, y: 1000)], radius: CGFloat(radius), erases: false)
            let url = try await runner.run(JobRequest(task: .remove, style: .standard, prompt: "", source: source,
                                                      strokes: [small], seed: 1)) { _ in }
            let saved = try ImageLoader.load(url)
            for direction in [1, -1] {
                let reds = (0..<100).map { pixel(saved, centre + direction * $0, 1000)[0] }
                let steps = zip(reds, reds.dropFirst()).map { abs(Int($0) - Int($1)) }
                XCTAssertLessThanOrEqual(steps.max() ?? 0, 40, "radius \(radius) at \(centre), \(direction): \(reds)")
                XCTAssertEqual(reds.last, 0)
            }
        }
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
