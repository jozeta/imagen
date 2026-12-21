import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Features without an installed model are greyed out: their buttons don't run, and the window says why.
@MainActor
final class StudioStateAvailabilityTests: XCTestCase {
    private var eightBit: ModelVariant { ModelCatalog.bundled.variant(id: "flux2-klein-4b-q8")! }

    private func noModels() -> [AppFeature: FeatureAvailability] {
        Dictionary(uniqueKeysWithValues: AppFeature.allCases.map { ($0, .unavailable(.noModel(recommended: eightBit))) })
    }

    func testGenerateDoesNothingWithoutAModel() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.setAvailability(noModels())

        XCTAssertFalse(state.canGenerate)
        state.generate()
        XCTAssertFalse(state.isRunning)
        XCTAssertEqual(fake.count, 0)

        state.setAvailability([.generate: .available(eightBit)])
        XCTAssertTrue(state.canGenerate)
    }

    func testEditsFollowTheirOwnFeature() {
        let state = StudioState(run: FakeJob().runner)
        state.mode = .edit
        state.editTask = .instruct
        XCTAssertEqual(state.currentFeature, .instruct)
        state.editTask = .remove
        XCTAssertEqual(state.currentFeature, .remove)
        XCTAssertTrue(state.isAvailable(.remove), "unknown counts as available")
        state.setAvailability([.remove: .unavailable(.unsupportedMac), .replace: .available(eightBit)])
        XCTAssertFalse(state.isAvailable(.remove))
        XCTAssertTrue(state.isAvailable(.replace))
        state.mode = .create
        XCTAssertEqual(state.currentFeature, .generate)
    }

    func testAModelsCheckIsKnownSoTheBannerWaitsForIt() async throws {
        let state = StudioState(run: FakeJob().runner)
        XCTAssertFalse(state.isCheckingModels)
        let gate = Gate()
        state.check { _ in await gate.wait() }
        XCTAssertTrue(state.isCheckingModels)
        await gate.open()
        try await waitFor { !state.isCheckingModels }
    }

    func testUncheckedMessageOffersACheck() {
        XCTAssertEqual(StudioState.uncheckedMessage(.generate, model: eightBit),
                       "FLUX.2 Klein 4B (8-bit) is on this Mac but hasn't been checked yet. Check it to turn Generate "
                           + "Image on.")
    }

    func testUnavailableMessages() {
        XCTAssertEqual(StudioState.unavailableMessage(.generate, reason: .noModel(recommended: eightBit),
                                                      downloadBytes: 8_330_000_000),
                       "Generate Image needs an image model. Download FLUX.2 Klein 4B (8-bit), 8.3 GB, recommended for "
                           + "this Mac, to turn it on.")
        XCTAssertEqual(StudioState.unavailableMessage(.instruct, reason: .noModel(recommended: eightBit),
                                                      downloadBytes: 4_000_000_000),
                       "Edit by instruction needs an image model. Download FLUX.2 Klein 4B (8-bit), 4.0 GB, recommended "
                           + "for this Mac, to turn it on.")
        XCTAssertEqual(StudioState.unavailableMessage(.generate, reason: .noModel(recommended: eightBit),
                                                      downloadBytes: 8_330_000_000, forChosenTier: true),
                       "Generate Image needs an image model. Download FLUX.2 Klein 4B (8-bit), 8.3 GB, recommended for "
                           + "the chosen tier, to turn it on.")
        XCTAssertEqual(StudioState.unavailableMessage(.extend, reason: .noModel(recommended: eightBit),
                                                      downloadBytes: 8_330_000_000),
                       "Extend needs an image model. Download FLUX.2 Klein 4B (8-bit), 8.3 GB, recommended for this "
                           + "Mac, to turn it on.")
        XCTAssertEqual(StudioState.unavailableHelp(.extend), "Extend needs a model. Download one in Settings → Models.")
        XCTAssertEqual(StudioState.unavailableMessage(.replace, reason: .unsupportedMac, downloadBytes: 0),
                       "Replace isn't available: imagen needs a Mac with Apple Silicon and at least 16 GB of memory.")
        XCTAssertEqual(StudioState.unavailableMessage(.remove, reason: .notAvailableYet, downloadBytes: 0),
                       "Remove isn't available yet. It's planned for a later version.")
        XCTAssertEqual(StudioState.unavailableHelp(.remove),
                       "Remove needs a model. Download one in Settings → Models.")
    }
}
