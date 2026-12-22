import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// The studio passes the opened file's stamp claim to every edit; the job checks it (`JobRunnerProvenanceTests`).
@MainActor
final class StudioStateProvenanceTests: XCTestCase {
    private var images: ImageFixtures!
    private let stroke = BrushStroke(points: [CGPoint(x: 150, y: 100)], radius: 30, erases: false)

    override func setUpWithError() throws {
        images = try ImageFixtures()
    }

    override func tearDown() {
        images.remove()
    }

    private func opened(_ fake: FakeJob, stamp: String?) async throws -> StudioState {
        let image = images.solid(width: 300, height: 200)
        let url = try ImageExporter.savePNG(image, to: images.folder, date: Date(),
                                            metadata: stamp.map { [ProvenanceStamp.metadataKey: $0] } ?? [:])
        let state = StudioState(run: fake.runner)
        state.open(url)
        try await waitFor { state.source != nil }
        return state
    }

    func testEditsCarryTheOpenedFilesStamp() async throws {
        let fake = FakeJob()
        let state = try await opened(fake, stamp: "abc123")
        state.editTask = .replace
        state.editPrompt = "a boat"
        state.addStroke(stroke)
        state.edit()
        try await waitFor { !fake.requests.isEmpty }
        XCTAssertEqual(fake.requests.last?.sourceStamp, "abc123")
    }

    func testAFileWithoutAStampCarriesNone() async throws {
        let fake = FakeJob()
        let state = try await opened(fake, stamp: nil)
        state.editTask = .replace
        state.editPrompt = "a boat"
        state.addStroke(stroke)
        state.edit()
        try await waitFor { !fake.requests.isEmpty }
        XCTAssertNil(fake.requests.last?.sourceStamp)
    }

    func testOpeningAnotherFileReplacesTheStamp() async throws {
        let fake = FakeJob()
        let state = try await opened(fake, stamp: "abc123")
        state.open(try images.write(images.solid(width: 64, height: 48), as: .png, name: "plain.png"))
        try await waitFor { state.source?.width == 64 }
        XCTAssertNil(state.sourceStamp)
    }

    func testAStampedReferenceFileMakesTheJobClaimAStamp() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        let stamped = try ImageExporter.savePNG(images.solid(width: 64, height: 64), to: images.folder, date: Date(),
                                                metadata: [ProvenanceStamp.metadataKey: "abc123"])
        state.addReferences([try images.write(images.solid(width: 32, height: 32), as: .png, name: "plain.png")])
        try await waitFor { state.references.count == 1 }
        state.prompt = "a woman on a beach"
        state.generate()
        try await waitFor { fake.requests.count == 1 }
        XCTAssertFalse(fake.requests[0].referencesClaimStamp)
        fake.fail(JobError.cancelled)
        try await waitFor { !state.isRunning }
        state.addReferences([stamped])
        try await waitFor { state.references.count == 2 }
        XCTAssertEqual(state.references.map(\.stamped), [false, true])
        state.generate()
        try await waitFor { fake.requests.count == 2 }
        XCTAssertTrue(fake.requests[1].referencesClaimStamp)
    }

    func testUseAgainKeepsTheReferencesClaim() async throws {
        let folder = images.folder
        _ = try images.write(images.solid(width: 40, height: 40), as: .png, name: "copy.png")
        let state = StudioState(run: FakeJob().runner, referenceURL: { folder.appendingPathComponent($0) })
        var item = HistoryItem(file: folder.appendingPathComponent("out.png"), date: Date(), task: .create,
                               style: .standard, prompt: "a woman", variantID: "flux2-klein-4b-q8", seed: 1, width: 64,
                               height: 64, references: ["copy.png"])
        item.referencesStamped = true
        state.useAgain(item)
        try await waitFor { state.references.count == 1 }
        XCTAssertEqual(state.references.map(\.stamped), [true])
    }
}
