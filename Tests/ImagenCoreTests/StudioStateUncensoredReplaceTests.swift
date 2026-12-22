import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Replace with an Uncensored style in the studio: offered only for a file that carries a stamp, with Uncensored
/// content on; everything else about edits and Uncensored styles is unchanged.
@MainActor
final class StudioStateUncensoredReplaceTests: XCTestCase {
    /// A well-formed stamp (the job checks it; the studio only looks at its form).
    static let stamp = String(repeating: "ab", count: 32)
    private var images: ImageFixtures!
    private let stroke = BrushStroke(points: [CGPoint(x: 150, y: 100)], radius: 30, erases: false)

    override func setUpWithError() throws {
        images = try ImageFixtures()
    }

    override func tearDown() {
        images.remove()
    }

    private func opened(_ fake: FakeJob, stamp: String?, adultContent: Bool = true) async throws -> StudioState {
        let url = try ImageExporter.savePNG(images.solid(width: 300, height: 200), to: images.folder, date: Date(),
                                            metadata: stamp.map { [ProvenanceStamp.metadataKey: $0] } ?? [:])
        let state = StudioState(run: fake.runner)
        state.setAdultContent(adultContent)
        state.open(url)
        try await waitFor { state.source != nil }
        state.editTask = .replace
        state.editPrompt = "a red dress"
        state.addStroke(stroke)
        return state
    }

    func testAStampedImageOffersUncensoredStylesForReplace() async throws {
        let fake = FakeJob()
        let state = try await opened(fake, stamp: Self.stamp)
        XCTAssertTrue(state.editStyleGroups.contains(.adult))
        state.style = .adultPhoto
        XCTAssertNil(state.adultBlockReason)
        XCTAssertEqual(state.currentFeature, .adult)
        XCTAssertTrue(state.canEdit)
        XCTAssertEqual(state.editStyle, .adultPhoto)
        state.edit()
        try await waitFor { fake.started }
        XCTAssertEqual(fake.requests.last?.style, .adultPhoto)
        XCTAssertEqual(fake.requests.last?.sourceStamp, Self.stamp)
    }

    func testOtherImagesAndEditsKeepUncensoredStylesOut() async throws {
        let state = try await opened(FakeJob(), stamp: nil)
        XCTAssertFalse(state.editStyleGroups.contains(.adult))
        state.style = .adultPhoto
        XCTAssertFalse(state.canEdit)
        XCTAssertEqual(state.adultBlockReason, "Uncensored styles can change only images imagen made on this Mac.")
        XCTAssertEqual(state.editStyle, .defaultStyle)
        // A claim mark alone proves nothing: not offered either.
        let marked = try await opened(FakeJob(), stamp: "")
        XCTAssertFalse(marked.editStyleGroups.contains(.adult))
        // Edit by instruction never takes one.
        let stamped = try await opened(FakeJob(), stamp: Self.stamp)
        stamped.style = .adultPhoto
        stamped.editTask = .instruct
        stamped.editPrompt = "make it night"
        XCTAssertFalse(stamped.editStyleGroups.contains(.adult))
        XCTAssertFalse(stamped.canEdit)
        XCTAssertEqual(stamped.adultBlockReason, "Uncensored styles can't edit by instruction.")
        // Nor while Uncensored content is off.
        let off = try await opened(FakeJob(), stamp: Self.stamp, adultContent: false)
        XCTAssertFalse(off.editStyleGroups.contains(.adult))
    }

    func testTheReplaceNoteForAnUncensoredStyle() {
        XCTAssertEqual(StudioState.replaceNote(style: .adultPhoto),
                       "Remade from the brushed part of this image, which imagen made; the rest stays as it is.")
    }
}
