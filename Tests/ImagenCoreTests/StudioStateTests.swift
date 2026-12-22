import Foundation
import XCTest
@testable import ImagenCore

@MainActor
final class StudioStateTests: XCTestCase {
    private let output = URL(fileURLWithPath: "/tmp/imagen-tests/2026-12-21 14.05.00.png")

    func testGenerateGoesThroughPhases() async throws {
        let fake = FakeJob()
        let item = HistoryItem(file: output, date: Date(), task: .create, style: .standard, prompt: "a lighthouse at dusk",
                               variantID: "flux2-klein-4b-q4", seed: 1, width: 1024, height: 1024)
        let state = StudioState(run: fake.runner, loadHistory: { [item] })
        state.style = .cartoon
        state.aspect = .portrait
        state.prompt = "a lighthouse at dusk"
        XCTAssertEqual(state.phase, .idle)

        state.generate()

        XCTAssertEqual(state.phase, .generating(0))
        XCTAssertTrue(state.isRunning)
        try await waitFor { fake.started }
        XCTAssertEqual(fake.requests.first?.task, .create)
        XCTAssertEqual(fake.requests.first?.style, .cartoon)
        XCTAssertEqual(fake.requests.first?.aspect, .portrait)
        XCTAssertEqual(fake.requests.first?.prompt, "a lighthouse at dusk")

        fake.emit(.generating(0.4))
        try await waitFor { state.phase == .generating(0.4) }
        fake.succeed(output)
        try await waitFor { state.phase == .done(output) }
        XCTAssertFalse(state.isRunning)
        XCTAssertEqual(state.history, [item])
    }

    func testCancelReturnsToIdle() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.generate()
        try await waitFor { fake.started }

        state.cancel()

        XCTAssertEqual(state.phase, .idle)
        XCTAssertFalse(state.isRunning)
        try await waitFor { fake.wasCancelled }
        // A late event or the job's own cancelled error don't bring the old job back.
        fake.emit(.generating(0.9))
        fake.fail(JobError.cancelled)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(state.phase, .idle)
    }

    func testFailureShowsMessage() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.generate()
        try await waitFor { fake.started }

        fake.fail(JobError.engine("MLX: tensor shape mismatch"))

        try await waitFor { !state.isRunning }
        XCTAssertEqual(state.phase, .failed("Something went wrong while making the image. Try again."))
    }

    func testSteppedDownShowsNoteForThatJob() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.generate()
        try await waitFor { fake.started }
        XCTAssertFalse(state.steppedDown)

        fake.emit(.steppedDown(to: "flux2-klein-4b-q8@1024", from: "flux2-klein-4b-bf16@2048"))

        try await waitFor { state.steppedDown }
        fake.succeed(output)
        try await waitFor { !state.isRunning }
        XCTAssertTrue(state.steppedDown, "the note stays for the rest of that job")
        XCTAssertEqual(state.sizeNote, "Made smaller to fit free memory")
        state.generate()
        XCTAssertFalse(state.steppedDown, "a new job starts without it")
        XCTAssertNil(state.sizeNote)
    }

    /// The model's largest measured size is below the tier's: a note of its own, not "made smaller to fit".
    func testLargestSizeShowsItsOwnNote() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.generate()
        try await waitFor { fake.started }

        fake.emit(.largestSize(side: 1024))

        try await waitFor { state.sizeNote != nil }
        XCTAssertEqual(state.sizeNote, "Made at 1024 × 1024, the largest size for this model")
        XCTAssertFalse(state.steppedDown)
        fake.succeed(output)
        try await waitFor { !state.isRunning }
        state.generate()
        XCTAssertNil(state.sizeNote, "a new job starts without it")
    }

    /// Files still opening as references: Generate and Improve wait, so the job doesn't start without them.
    func testGenerateAndImproveWaitForReferencesBeingAdded() {
        let state = StudioState(run: FakeJob().runner, improve: { _, _, _, _ in "" })
        state.prompt = "the cat from image 1"
        XCTAssertTrue(state.canGenerate)
        XCTAssertTrue(state.canImprove)
        state.addingReferences = 1
        XCTAssertFalse(state.canGenerate)
        XCTAssertFalse(state.canImprove)
        state.addingReferences = 0
        XCTAssertTrue(state.canGenerate)
    }

    func testGenerateDisabledWhileRunning() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        XCTAssertFalse(state.canGenerate, "an empty description can't be created")
        state.prompt = "   "
        XCTAssertFalse(state.canGenerate)
        state.prompt = "a cat"
        XCTAssertTrue(state.canGenerate)

        state.generate()
        XCTAssertFalse(state.canGenerate)
        state.generate()
        try await waitFor { fake.started }
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(fake.requests.count, 1)
        state.mode = .edit
        fake.succeed(output)
        try await waitFor { !state.isRunning }
        XCTAssertFalse(state.canGenerate, "Create is for create mode")
    }

    func testShowingAHistoryItem() async throws {
        let state = StudioState(run: FakeJob().runner)
        let item = HistoryItem(file: output, date: Date(), task: .create, style: .art, prompt: "a fox",
                               variantID: "flux2-klein-4b-q4", seed: 1, width: 512, height: 512)

        state.mode = .edit

        state.show(item)

        XCTAssertEqual(state.mode, .create)
        XCTAssertEqual(state.phase, .done(output))
        XCTAssertEqual(state.shownPrompt, "a fox")
    }

    func testRefreshHistoryLoadsTheStore() async {
        let item = HistoryItem(file: output, date: Date(), task: .create, style: .art, prompt: "a fox",
                               variantID: "flux2-klein-4b-q4", seed: 1, width: 512, height: 512)
        let state = StudioState(run: FakeJob().runner, loadHistory: { [item] })

        await state.refreshHistory()

        XCTAssertEqual(state.history, [item])
    }

    func testPercentText() {
        XCTAssertEqual(StudioState.percentText(0.4), "40 percent")
        XCTAssertEqual(StudioState.percentText(0), "0 percent")
        XCTAssertEqual(StudioState.percentText(1), "100 percent")
        XCTAssertEqual(StudioState.percentText(1.7), "100 percent")
    }

    func testEveryJobErrorHasMessage() {
        let gib: Int64 = 1 << 30
        let errors: [JobError] = [
            .prompt(.empty), .prompt(.tooLong(max: 1000)),
            .selection(.unsupportedMac), .selection(.featureUnavailable(.replace)),
            .memory(neededBytes: 12 * gib + gib / 2, availableBytes: 3 * gib),
            .selection(.notInstalled(.create)),
            .sizeUnavailable, .imageTooSmall, .areaTooThin, .mask(.empty), .missingSource, .modelMissing,
            .engine("raw-engine"), .composite, .save("raw-save"), .cancelled, .tooManyReferences(max: 3),
            .contentRefused(.sexualContentWithPerson), .contentRefused(.minors), .layoutUnavailable(.taller, .imageTooThin),
            .upscaleTooLarge(.x2), .missingUpscaleFactor, .unsupportedTask(.select), .adultTextOnly, .adultNeedsImagenImage,
            .selection(.needsMoreMemory(.large))]
        for error in errors {
            // Exhaustive on purpose: a new JobError case doesn't compile here until it is given a message.
            switch error {
            case .prompt, .selection, .memory, .sizeUnavailable, .imageTooSmall, .areaTooThin, .mask, .missingSource,
                 .modelMissing, .engine, .composite, .save, .cancelled, .tooManyReferences, .contentRefused,
                 .layoutUnavailable, .upscaleTooLarge, .missingUpscaleFactor, .unsupportedTask, .adultTextOnly,
                 .adultNeedsImagenImage:
                let message = StudioState.message(for: error)
                XCTAssertFalse(message.isEmpty, "\(error)")
                XCTAssertFalse(message.contains("raw"), "\(error) leaks the raw error: \(message)")
                XCTAssertFalse(message.contains("JobError"), "\(error)")
            }
        }

        XCTAssertEqual(StudioState.message(for: .prompt(.empty)), "Describe what you want to see.")
        XCTAssertEqual(StudioState.message(for: .selection(.unsupportedMac)),
                       "imagen needs a Mac with Apple Silicon and at least 16 GB of memory.")
        XCTAssertEqual(StudioState.message(for: .memory(neededBytes: 12 * gib + gib * 4 / 10, availableBytes: 3 * gib)),
                       "Not enough free memory: this needs about 12.4 GB, 3.0 GB is free. Quit other apps and try again.")
        XCTAssertEqual(StudioState.message(for: .modelMissing),
                       "The model for this isn't on this Mac. Download it in Settings → Models.")
        XCTAssertEqual(StudioState.message(for: .mask(.empty)), "Brush over the part you want to change first.")
        XCTAssertEqual(StudioState.message(for: .selection(.featureUnavailable(.instruct))),
                       "This isn't available yet. It's planned for a later version.")
        XCTAssertEqual(StudioState.message(for: .engine("x")), "Something went wrong while making the image. Try again.")
        XCTAssertEqual(StudioState.message(for: .sizeUnavailable), "This size isn't available on this Mac yet.")
        XCTAssertEqual(StudioState.message(for: .missingSource), "Open an image first.")
        XCTAssertEqual(StudioState.message(for: .layoutUnavailable(.taller, .imageTooThin)),
                       "This image is too wide and thin to grow this way.")
        XCTAssertEqual(StudioState.message(for: .layoutUnavailable(.zoomOut, .canvasTooThin)),
                       "This image is too long and narrow to zoom out at this Mac's image size.")
        XCTAssertEqual(StudioState.message(for: .layoutUnavailable(nil, .alreadyThatShape)), "Choose a layout first.")
        XCTAssertEqual(StudioState.message(for: .upscaleTooLarge(.x4)), "The result would be over 64 megapixels.")
        XCTAssertEqual(StudioState.message(for: .missingUpscaleFactor), "Choose how much larger first.")
        XCTAssertEqual(StudioState.message(for: .tooManyReferences(max: 3)), "Use up to 3 images. Remove one and try again.")
        XCTAssertEqual(StudioState.message(for: .imageTooSmall), "This image is too small to edit (at least 64 × 64 pixels).")
        XCTAssertEqual(StudioState.message(for: .areaTooThin),
                       "This area is too long and thin to edit here. Brush a slightly larger area and try again.")
        XCTAssertEqual(StudioState.message(for: .composite), "Something went wrong while making the image. Try again.")
        XCTAssertEqual(StudioState.message(for: .save("x")),
                       "The image couldn't be saved. Check that the output folder exists and has free space.")
    }

    func testEveryDownloadErrorHasMessage() {
        let errors: [DownloadError] = [.notEnoughDisk(needed: 8_200_000_000, available: 1), .hashMismatch(file: "raw-file.bin"),
                                       .badStatus(503), .disallowedHost, .cancelled, .network("raw-net")]
        for error in errors {
            XCTAssertFalse(StudioState.message(for: error).contains("raw"), "\(error)")
        }
        XCTAssertEqual(StudioState.message(for: DownloadError.notEnoughDisk(needed: 8_200_000_000, available: 1)),
                       "Not enough disk space: the model needs 8.2 GB.")
        XCTAssertEqual(StudioState.message(for: DownloadError.badStatus(503)),
                       "The download didn't finish. Check your connection and try again.")
    }

    func testNumbersIgnoreTheUserLocale() {
        // One decimal with a point, whatever the locale (a Swedish Mac would otherwise write "12,4").
        XCTAssertEqual(StudioState.gigabytes(12_400_000_000, unit: 1_000_000_000), "12.4")
    }
}

/// Jobs that overlap (a cancelled job still finishing while a newer one runs), and the size caption.
extension StudioStateTests {
    func testShowingAHistoryItemOrCancellingClearsTheSteppedDownNote() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.generate()
        try await waitFor { fake.started }
        fake.emit(.steppedDown(to: "flux2-klein-4b-q8@1024", from: "flux2-klein-4b-bf16@2048"))
        try await waitFor { state.steppedDown }

        state.cancel()

        XCTAssertFalse(state.steppedDown)
        fake.fail(JobError.cancelled)

        state.generate()
        try await waitFor { fake.count == 2 && fake.started }
        fake.emit(.steppedDown(to: "flux2-klein-4b-q8@1024", from: "flux2-klein-4b-bf16@2048"))
        try await waitFor { state.steppedDown }
        fake.succeed(output)
        try await waitFor { !state.isRunning }
        state.show(HistoryItem(file: output, date: Date(), task: .create, style: .art, prompt: "a fox",
                               variantID: "flux2-klein-4b-q4", seed: 1, width: 512, height: 512))

        XCTAssertFalse(state.steppedDown)
    }

    func testACancelledJobsLateResultAndEventsDoNotTouchANewerJob() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.generate()
        try await waitFor { fake.started }
        state.cancel()
        state.generate()
        try await waitFor { fake.count == 2 && fake.started }

        fake.emit(.generating(0.9), job: 0)
        fake.emit(.steppedDown(to: "flux2-klein-4b-q8@1024", from: "flux2-klein-4b-bf16@2048"), job: 0)
        fake.succeed(URL(fileURLWithPath: "/tmp/imagen-tests/old.png"), job: 0)
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(state.phase, .generating(0))
        XCTAssertFalse(state.steppedDown)
        XCTAssertTrue(state.isRunning)
        fake.emit(.generating(0.5), job: 1)
        try await waitFor { state.phase == .generating(0.5) }
        fake.succeed(output, job: 1)
        try await waitFor { state.phase == .done(output) }
    }

    func testSizeCaptionNamesTheShapeAndItsPixels() {
        XCTAssertEqual(StudioState.sizeCaption(.square, style: .standard, tier: .xlarge), "Square · 2048 × 2048")
        XCTAssertEqual(StudioState.sizeCaption(.landscape, style: .standard, tier: .medium), "Landscape · 1216 × 832")
        XCTAssertEqual(StudioState.sizeCaption(.portrait, style: .standard, tier: .medium), "Portrait · 832 × 1216")
        XCTAssertEqual(StudioState.sizeCaption(.square, style: .text, tier: .xlarge), "Square · 1024 × 1024")
        XCTAssertEqual(StudioState.sizeCaption(.square, style: .standard, tier: .unsupported), "Square")
    }

    // MARK: - Style

    func testOneStyleForCreateAndEditReportedWhenItChanges() {
        let state = StudioState(run: FakeJob().runner)
        XCTAssertEqual(state.style, .standard)
        var reported: [Style] = []
        state.onChoiceChange = { reported.append($0) }
        state.style = .watercolour
        state.mode = .edit
        XCTAssertEqual(state.style, .watercolour, "Edit uses the same style")
        state.style = .watercolour
        state.style = .neonSign
        XCTAssertEqual(reported, [.watercolour, .neonSign])
    }

    func testRestoredChoiceIsNotReported() {
        let state = StudioState(run: FakeJob().runner)
        var reported: [Style] = []
        state.onChoiceChange = { reported.append($0) }
        state.restoreStyle(.pixelArt)
        XCTAssertEqual(state.style, .pixelArt)
        XCTAssertEqual(reported, [])
        XCTAssertNotNil(state.onChoiceChange)
    }

    func testCreateSendsTheChosenStyle() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.style = .darkAntihero
        state.prompt = "a black dog"
        state.generate()
        try await waitFor { fake.started }
        XCTAssertEqual(fake.requests.first?.style, .darkAntihero)
    }

    func testSizeCaptionForALetteringStyle() {
        XCTAssertEqual(StudioState.sizeCaption(.square, style: .poster, tier: .xlarge), "Square · 1024 × 1024")
        XCTAssertEqual(StudioState.sizeCaption(.square, style: .watercolour, tier: .xlarge), "Square · 2048 × 2048")
    }
}
