import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Replace with an Uncensored style, on an image imagen proves it made: Z-Image runs the crop as image to image, then
/// the job blends it back like any Replace. Anything else stays text only.
final class UncensoredReplaceTests: XCTestCase {
    /// Planned on Z-Image's own measured Replace peaks (image to image adds the VAE encoder), at the Uncensored sides.
    func testItIsPlannedAsZImageReplaceWork() throws {
        let request = JobRequest(task: .replace, style: .adultPainting, prompt: "a red dress", source: nil)
        XCTAssertEqual(request.workKind, .replace)
        XCTAssertEqual(WorkSizes.maxSide(tier: .xlarge, kind: .replace, style: .adultPainting), 1536)
        for id in ["zimage-turbo", "zimage-turbo-bf16", "zimage-base", "zimage-beyond-reality"] {
            let variant = try XCTUnwrap(ModelCatalog.bundled.variant(id: id))
            XCTAssertEqual(variant.peaks.filter { $0.kind == .replace }.map(\.side), [768, 1024, 1536], id)
        }
        let selection = try ModelSelector.select(style: .adultPainting, task: .replace, kind: .replace, tier: .xlarge,
                                                 catalog: .bundled, installed: ["zimage-turbo", "flux2-klein-4b-bf16"])
        XCTAssertEqual(selection.preferred.id, "zimage-turbo")
        XCTAssertThrowsError(try ModelSelector.select(style: .adultPainting, task: .instruct, kind: .instruct,
                                                      tier: .xlarge, catalog: .bundled, installed: ["zimage-turbo"]))
    }

    func testThePromptPutsTheLookFirst() throws {
        let prompt = try ProfilePreset.styledPrompt("a red dress", style: .adultPhoto, task: .replace)
        XCTAssertTrue(prompt.hasPrefix(Style.adultPhoto.look), prompt)
        XCTAssertTrue(prompt.contains("a red dress"))
    }

    func testOnlyAProvenImageMayBeChangedWithAnUncensoredStyle() {
        var request = JobRequest(task: .replace, style: .adultPhoto, prompt: "a red dress",
                                 source: JobRunnerTests.solid(64, 64, red: 1, green: 1, blue: 1))
        XCTAssertThrowsError(try JobRunner.checkInputs(request)) {
            XCTAssertEqual($0 as? JobError, .adultNeedsImagenImage)
        }
        request.sourceIsProven = true
        XCTAssertNoThrow(try JobRunner.checkInputs(request))
        request.task = .instruct
        XCTAssertThrowsError(try JobRunner.checkInputs(request)) { XCTAssertEqual($0 as? JobError, .adultTextOnly) }
    }

    @MainActor
    func testTheMessageSaysWhichImages() {
        XCTAssertEqual(StudioState.message(for: .adultNeedsImagenImage),
                       "Uncensored styles can change only images imagen made on this Mac.")
    }
}

extension JobRunnerTests {
    func testAnUncensoredReplaceOfAProvenImageRunsOnZImageAndIsStamped() async throws {
        let fixture = try uncensoredFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine, faces: true,
                                     provenanceKeys: InMemoryProvenanceKeyStore(key: Self.provenanceKey))
        let source = Self.solid(256, 256, red: 0.8, green: 0.6, blue: 0.5)
        var request = JobRequest(task: .replace, style: .adultPhoto, prompt: "a red dress", source: source,
                                 strokes: [BrushStroke(points: [CGPoint(x: 128, y: 128)], radius: 40, erases: false)])
        request.sourceStamp = ProvenanceStamp.sign(source, key: Self.provenanceKey)
        let url = try await runner.run(request) { _ in }
        let requests = await engine.requests
        let sent = try XCTUnwrap(requests.last)
        XCTAssertEqual(sent.variant.id, "zimage")
        guard case .inpaint = sent.input else { return XCTFail("\(sent.input)") }
        let stamp = try XCTUnwrap(ImageExporter.metadata(at: url)[ProvenanceStamp.metadataKey])
        XCTAssertTrue(ProvenanceStamp.verify(try ImageLoader.load(url), stamp: stamp, key: Self.provenanceKey))
        // Unproven (no stamp): refused before anything runs.
        request.sourceStamp = nil
        await assertJobError(.adultNeedsImagenImage) { try await runner.run(request) { _ in } }
    }
}
