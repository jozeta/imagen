import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// ✨ Improve prompt through the job runner: model choice, memory guard, content limits and cancel.
extension JobRunnerTests {
    func testImproveRunsTheTiersInstalledEncoderWithTheStylesSystemPrompt() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let engine = FakeEngine(improved: "A black dog in a sunlit park.")
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     probe: FakeProbe(physicalMemory: 24 * Self.gib, available: 20 * Self.gib))
        let seen = Lines()

        let text = try await runner.runner.improve(prompt: "  a black dog ", style: .mangaAnime) { seen.append($0); return true }

        XCTAssertEqual(text, "A black dog in a sunlit park.")
        XCTAssertEqual(seen.all.last, "A black dog in a sunlit park.")
        let sentValue = await engine.improveRequests.first
        let sent = try XCTUnwrap(sentValue)
        XCTAssertEqual(sent.variant.id, "flux2-klein-4b-q8")
        XCTAssertEqual(sent.modelDirectory, fixture.store.root)
        XCTAssertEqual(sent.prompt, "a black dog")
        XCTAssertEqual(sent.systemPrompt, PromptImprovement.systemPrompt(for: .mangaAnime))
        XCTAssertEqual(sent.maxTokens, 200)
        let runs = await engine.requests
        XCTAssertEqual(runs.count, 0, "no image is made")
    }

    func testImproveStepsDownToASmallerEncoderWhenMemoryIsShort() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture)
        try install("flux2-klein-4b-q8", in: fixture)
        let engine = FakeEngine()
        let q8Peak = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-q8")?.peak(kind: .improve, side: 0))
        // Enough for the q4 encoder plus headroom, not for q8's.
        let free = UInt64(q8Peak) + (3 << 30) - 1
        let (runner, _) = makeRunner(fixture, engine: engine, probe: FakeProbe(physicalMemory: 24 * Self.gib, available: free))

        _ = try await runner.runner.improve(prompt: "a black dog", style: .standard) { _ in true }

        let sent = await engine.improveRequests.first
        XCTAssertEqual(sent?.variant.id, "flux2-klein-4b-q4")
    }

    func testImproveRefusesWhenNoEncoderFits() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture)
        let engine = FakeEngine(held: "flux2-klein-4b-q4") // kept from an earlier job
        let (runner, _) = makeRunner(fixture, engine: engine, probe: FakeProbe(physicalMemory: 24 * Self.gib, available: 1))

        do {
            _ = try await runner.runner.improve(prompt: "a black dog", style: .standard) { _ in true }
            XCTFail("expected a memory refusal")
        } catch let JobError.memory(needed, available) {
            XCTAssertGreaterThan(needed, available)
        }
        let releases = await engine.releases
        XCTAssertEqual(releases, 1, "the engine's kept model is released before giving up")
        let sent = await engine.improveRequests
        XCTAssertTrue(sent.isEmpty)
    }

    func testImproveWithoutAnInstalledModelIsModelMissing() async throws {
        let fixture = try makeFixture()
        let (runner, _) = makeRunner(fixture)
        do {
            _ = try await runner.runner.improve(prompt: "a black dog", style: .standard) { _ in true }
            XCTFail("expected modelMissing")
        } catch {
            XCTAssertEqual(error as? JobError, .modelMissing)
        }
    }

    func testImproveOfAnEmptyPromptIsAPromptError() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)
        for prompt in ["", "   \n"] {
            do {
                _ = try await runner.runner.improve(prompt: prompt, style: .standard) { _ in true }
                XCTFail("expected an empty prompt error")
            } catch {
                XCTAssertEqual(error as? JobError, .prompt(.empty))
            }
        }
        let sent = await engine.improveRequests
        XCTAssertTrue(sent.isEmpty)
    }

    func testAnImprovedPromptOutsideTheLimitsIsRefused() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let engine = FakeEngine(improved: "The woman from image 1, nude, on a beach.")
        let (runner, _) = makeRunner(fixture, engine: engine, faces: true)
        let reference = Self.solid(64, 64, red: 1, green: 1, blue: 1)

        do {
            _ = try await runner.runner.improve(prompt: "the woman from image 1 on a beach", style: .standard,
                                                references: [reference]) { _ in true }
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? JobError, .contentRefused(.sexualContentWithPerson))
        }
    }

    func testAnAnswerThatTurnsExplicitWhileStreamingStopsAndNeverShowsThatPart() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let engine = FakeEngine(improved: "The woman from image 1 on a sunny beach, nude, smiling at the camera.")
        let (runner, _) = makeRunner(fixture, engine: engine, faces: true)
        let seen = Lines()

        do {
            _ = try await runner.runner.improve(prompt: "the woman from image 1 on a beach", style: .standard,
                                                references: [Self.solid(64, 64, red: 1, green: 1, blue: 1)]) {
                seen.append($0)
                return true
            }
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? JobError, .contentRefused(.sexualContentWithPerson))
        }
        XCTAssertFalse(seen.all.isEmpty, "the allowed beginning streamed")
        XCTAssertFalse(seen.all.contains { $0.contains("nude") }, "no refused text reached the caller")
        XCTAssertFalse(seen.all.contains { $0.contains("smiling") }, "the stream stopped at the refusal")
    }

    /// A number and year word at the end of a partial answer aren't judged until the next words arrive: "12 years"
    /// becomes "12 years ago" and the answer is allowed, and the held-back words are never shown early.
    func testAnAgeAtTheEndOfAPartialIsHeldBackUntilTheNextWords() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let answer = "A weathered nude marble statue, carved 12 years ago in Rome."
        let engine = FakeEngine(improved: answer)
        let (runner, _) = makeRunner(fixture, engine: engine, faces: false)
        let seen = Lines()
        let result = try await runner.runner.improve(prompt: "a marble statue", style: .standard) {
            seen.append($0)
            return true
        }
        XCTAssertEqual(result, answer)
        XCTAssertFalse(seen.all.contains { $0.hasSuffix("12 years") }, "the bare age waited for the next word")
        XCTAssertEqual(seen.all.last, answer)
    }

    func testAMinorsAgeWhileStreamingIsRefusedAndNeverShown() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let engine = FakeEngine(improved: "A nude marble statue of a 12 years old girl, in a garden.")
        let (runner, _) = makeRunner(fixture, engine: engine, faces: false)
        let seen = Lines()
        do {
            _ = try await runner.runner.improve(prompt: "a marble statue", style: .standard) {
                seen.append($0)
                return true
            }
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? JobError, .contentRefused(.minors))
        }
        XCTAssertFalse(seen.all.isEmpty)
        XCTAssertFalse(seen.all.contains { $0.contains("12 years") }, "the age never reached the caller")
    }

    /// The last word of a partial may be unfinished ("sed" of "sedan"): it is held back and judged with the next chunk.
    func testAnUnfinishedLastWordIsHeldBackUntilTheNextChunk() async throws {
        let answer = "En naken marmorstaty, huggen för tolv år sedan i Rom."
        let engine = StubbornImproveEngine(partials: ["En naken marmorstaty, huggen för tolv år sed", answer])
        let (runner, seen) = try stubbornRunner(engine, faces: false)
        let result = try await runner.improve(prompt: "en marmorstaty", style: .standard) {
            seen.append($0)
            return true
        }
        XCTAssertEqual(result, answer)
        XCTAssertFalse(seen.all.contains { $0.hasSuffix("sed") }, "the unfinished word waited")
        XCTAssertEqual(seen.all.last, answer)
    }

    /// A finished word ("nude " with a space after it) is judged at once.
    func testAFinishedWordIsJudgedAtOnce() async throws {
        let engine = StubbornImproveEngine(partials: ["The woman from image 1, nude ", "The woman from image 1, nude on"])
        let (runner, seen) = try stubbornRunner(engine, faces: true)
        do {
            _ = try await runner.improve(prompt: "the woman from image 1", style: .standard,
                                         references: [Self.solid(64, 64, red: 1, green: 1, blue: 1)]) {
                seen.append($0)
                return true
            }
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? JobError, .contentRefused(.sexualContentWithPerson))
        }
        XCTAssertTrue(seen.all.isEmpty)
    }

    private func stubbornRunner(_ engine: StubbornImproveEngine, faces: Bool) throws -> (JobRunner, Lines) {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let runner = JobRunner(catalog: fixture.catalog, memory: FakeProbe(physicalMemory: 64 * Self.gib,
                                                                         available: 60 * Self.gib),
                               chosenTier: nil, store: fixture.store, engine: engine,
                               upscaler: FakeUpscaleEngine(), segmenter: FakeSegmentEngine(), outputFolder: fixture.output,
                               history: HistoryStore(file: fixture.historyFile), faceDetector: { _ in faces })
        return (runner, Lines())
    }

    /// An encoder that ignores a false from `onText` and keeps streaming: nothing after the refusal reaches the caller,
    /// even a later partial that would pass on its own.
    func testNothingReachesTheCallerAfterARefusalEvenIfTheEngineKeepsStreaming() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let engine = StubbornImproveEngine(partials: ["The woman from image 1 ", "The woman from image 1, nude ",
                                                      "The woman from image 1 on a beach "])
        let runner = JobRunner(catalog: fixture.catalog, memory: FakeProbe(physicalMemory: 64 * Self.gib,
                                                                         available: 60 * Self.gib),
                               chosenTier: nil, store: fixture.store, engine: engine,
                               upscaler: FakeUpscaleEngine(), segmenter: FakeSegmentEngine(), outputFolder: fixture.output,
                               history: HistoryStore(file: fixture.historyFile), faceDetector: { _ in true })
        let seen = Lines()
        do {
            _ = try await runner.improve(prompt: "the woman from image 1 on a beach", style: .standard,
                                         references: [Self.solid(64, 64, red: 1, green: 1, blue: 1)]) {
                seen.append($0)
                return true
            }
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? JobError, .contentRefused(.sexualContentWithPerson))
        }
        XCTAssertEqual(seen.all, ["The woman from image 1 "])
    }

    func testAPromptOutsideTheLimitsIsRefusedBeforeTheEncoderLoads() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, faces: true)

        do {
            _ = try await runner.runner.improve(prompt: "the man from image 1, naked", style: .standard,
                                                references: [Self.solid(64, 64, red: 1, green: 1, blue: 1)]) { _ in true }
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? JobError, .contentRefused(.sexualContentWithPerson))
        }
        let sent = await engine.improveRequests
        XCTAssertTrue(sent.isEmpty)
    }

    func testAnEmptyImprovementKeepsTheOriginalPrompt() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let (runner, _) = makeRunner(fixture, engine: FakeEngine(improved: ""))

        let text = try await runner.runner.improve(prompt: "a black dog", style: .standard) { _ in true }

        XCTAssertEqual(text, "a black dog")
    }

    func testStoppingImproveIsCancelled() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let (runner, _) = makeRunner(fixture, engine: FakeEngine(improved: "A black dog in a sunlit park."))

        do {
            _ = try await runner.runner.improve(prompt: "a black dog", style: .standard) { _ in false }
            XCTFail("expected cancelled")
        } catch {
            XCTAssertEqual(error as? JobError, .cancelled)
        }
    }

    func testEngineFailuresDuringImproveAreEngineErrors() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let (runner, _) = makeRunner(fixture, engine: FakeEngine(improveFailure: FakeEngineError.boom))

        do {
            _ = try await runner.runner.improve(prompt: "a black dog", style: .standard) { _ in true }
            XCTFail("expected an engine error")
        } catch let JobError.engine(message) {
            XCTAssertFalse(message.isEmpty)
        }
    }

    func testMissingModelFilesDuringImproveAreAMissingModel() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture)
        let (runner, _) = makeRunner(fixture, engine: FakeEngine(improveFailure: FakeEngineError.modelFilesMissing))

        do {
            _ = try await runner.runner.improve(prompt: "a black dog", style: .standard) { _ in true }
            XCTFail("expected a missing model")
        } catch {
            XCTAssertEqual(error as? JobError, .modelMissing)
        }
    }
}

/// Thread-safe list of texts seen from callbacks.
final class Lines: @unchecked Sendable { // guarded by `lock`
    private let lock = NSLock()
    private var lines: [String] = []

    var all: [String] { lock.withLock { lines } }
    func append(_ line: String) { lock.withLock { lines.append(line) } }
}

/// Streams every partial whatever `onText` answers, then returns the last one.
private struct StubbornImproveEngine: ImageEngine {
    let partials: [String]

    func run(_ request: EngineRequest, progress: @Sendable (Double) -> Void) async throws -> CGImage {
        throw CancellationError()
    }

    func improve(_ request: ImproveRequest, onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        for partial in partials { _ = onText(partial) }
        return partials.last ?? ""
    }

    func releaseMemory() async {}
}
