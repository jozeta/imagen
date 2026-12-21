import CoreGraphics
import XCTest
@testable import ImagenCore

/// Reference images: scaling within 0.5 MP, face detection, the memory guard's reference kind and work sizes.
final class ReferenceImageTests: XCTestCase {
    private func image(_ width: Int, _ height: Int) -> CGImage {
        JobRunnerTests.solid(width, height, red: 0.2, green: 0.6, blue: 0.4)
    }

    func testMaxPixelsIsHalfAMegapixel() {
        XCTAssertEqual(ReferenceScaling.maxPixels, 524_288)
    }

    func testALargeReferenceIsScaledDownKeepingItsAspect() throws {
        for (width, height) in [(1024, 1024), (4000, 3000), (3000, 4000), (6000, 1000)] {
            let scaled = ReferenceScaling.scaled(image(width, height), maxPixels: ReferenceScaling.maxPixels)
            XCTAssertLessThanOrEqual(scaled.width * scaled.height, ReferenceScaling.maxPixels, "\(width)×\(height)")
            XCTAssertEqual(Double(scaled.width) / Double(scaled.height), Double(width) / Double(height),
                           accuracy: 0.1 * Double(width) / Double(height), "\(width)×\(height)")
            XCTAssertEqual(scaled.width % 32, 0)
            XCTAssertEqual(scaled.height % 32, 0)
        }
    }

    func testASmallReferenceIsNotScaledUp() {
        let scaled = ReferenceScaling.scaled(image(640, 448), maxPixels: ReferenceScaling.maxPixels)
        XCTAssertEqual([scaled.width, scaled.height], [640, 448])
    }

    func testTinyAndExtremeReferencesStayWithinLimitsWithoutCrashing() {
        for (width, height) in [(64, 64), (1, 1), (20_000, 10), (10, 20_000), (40_000, 40)] {
            let scaled = ReferenceScaling.scaled(image(width, height), maxPixels: ReferenceScaling.maxPixels)
            XCTAssertLessThanOrEqual(scaled.width * scaled.height, ReferenceScaling.maxPixels, "\(width)×\(height)")
            XCTAssertGreaterThanOrEqual(min(scaled.width, scaled.height), 32, "\(width)×\(height)")
            XCTAssertEqual(scaled.width % 32, 0)
            XCTAssertEqual(scaled.height % 32, 0)
        }
    }

    func testAPlainImageHasNoFace() async {
        let found = await FaceDetector.containsFace(image(512, 512))
        XCTAssertFalse(found)
    }

    func testReferenceWorkSizesPerTier() {
        XCTAssertEqual(WorkSizes.maxSide(tier: .small, kind: .reference, style: .standard), 768)
        XCTAssertEqual(WorkSizes.maxSide(tier: .medium, kind: .reference, style: .standard), 1024)
        XCTAssertEqual(WorkSizes.maxSide(tier: .large, kind: .reference, style: .standard), 1024)
        XCTAssertEqual(WorkSizes.maxSide(tier: .xlarge, kind: .reference, style: .standard), 1536)
        XCTAssertEqual(WorkSizes.maxSide(tier: .xlarge, kind: .reference, style: .text), 1024)
        XCTAssertNil(WorkSizes.maxSide(tier: .unsupported, kind: .reference, style: .standard))
    }

    func testACreateWithReferencesIsReferenceWork() {
        let plain = JobRequest(task: .create, style: .standard, prompt: "a cat")
        XCTAssertEqual(plain.workKind, .create)
        let withRefs = JobRequest(task: .create, style: .standard, prompt: "a cat", references: [image(64, 64)])
        XCTAssertEqual(withRefs.workKind, .reference)
    }

    /// Highest measured peak (post-M1 spike, Part 1) plus 1.5 GiB of run-to-run noise.
    func testBundledReferencePeaksAreTheMeasuredOnes() throws {
        let margin: Int64 = 1_610_612_736
        let expected: [(String, Int, Int64)] = [ // swiftlint:disable:this large_tuple
            ("flux2-klein-4b-q4", 768, 11_037_837_184), ("flux2-klein-4b-q4", 1024, 14_950_467_240),
            ("flux2-klein-4b-q8", 1024, 17_557_686_216),
            ("flux2-klein-4b-bf16", 1024, 20_536_990_272), ("flux2-klein-4b-bf16", 1536, 31_153_789_624),
        ]
        for (id, side, measured) in expected {
            let variant = try XCTUnwrap(ModelCatalog.bundled.variant(id: id))
            XCTAssertEqual(variant.peak(kind: .reference, side: side), measured + margin, "\(id) \(side)")
        }
        let cells = ModelCatalog.bundled.variants.flatMap { variant in
            variant.peaks.filter { $0.kind == .reference }.map { "\(variant.id)@\($0.side)" }
        }
        XCTAssertEqual(cells.count, expected.count, "only measured sizes: \(cells)")
    }

    func testGuardUsesReferencePeaks() throws {
        let gib: Int64 = 1 << 30
        var base = try XCTUnwrap(ModelCatalog.bundled.variant(id: "flux2-klein-4b-q8"))
        base.peaks = [PeakMemory(kind: .create, side: 1024, bytes: 10 * gib),
                      PeakMemory(kind: .reference, side: 1024, bytes: 20 * gib)]
        let variant = try XCTUnwrap(ModelCatalog(variants: [base]).variant(id: base.id))
        let create = Selection(preferred: variant, fallbacks: [], kind: .create, maxSide: 1024)
        let reference = Selection(preferred: variant, fallbacks: [], kind: .reference, maxSide: 1024)
        XCTAssertEqual(MemoryGuard.decide(create, availableBytes: 15 * gib), .load(LoadPlan(variant: variant, side: 1024)))
        XCTAssertEqual(MemoryGuard.decide(reference, availableBytes: 15 * gib),
                       .refuse(neededBytes: 23 * gib, availableBytes: 15 * gib))
        XCTAssertEqual(MemoryGuard.decide(reference, availableBytes: 23 * gib),
                       .load(LoadPlan(variant: variant, side: 1024)))
    }

    /// Every tier's preferred variant has a measured reference peak at its largest reference side, and the bundled
    /// ladder can always step down to q4 at 768.
    func testEveryTierCanJudgeReferenceWork() throws {
        for tier in MemoryTier.allCases where tier != .unsupported {
            for style in [Style.standard, .text] {
                let selection = try ModelSelector.select(style: style, task: .create, kind: .reference, tier: tier,
                                                         catalog: .bundled)
                XCTAssertNotNil(selection.preferred.peak(kind: .reference, side: selection.maxSide), "\(tier) \(style)")
                let fourBit = try XCTUnwrap(ModelCatalog.bundled.variant(id: "flux2-klein-4b-q4"))
                XCTAssertNotNil(fourBit.peak(kind: .reference, side: 768))
            }
        }
    }

    func testComicAndMangaPresetsAskForNoLetteringOnlyWithReferences() throws {
        let comic = try XCTUnwrap(Style.allCases.first { $0.group == .comic })
        for style in [comic, .mangaAnime] {
            let with = try ProfilePreset.styledPrompt("the man in image 1", style: style, task: .create, hasReferences: true)
            XCTAssertTrue(with.contains(ProfilePreset.noLetteringWithReferences), "\(style)")
            let without = try ProfilePreset.styledPrompt("the man", style: style, task: .create)
            XCTAssertFalse(without.contains(ProfilePreset.noLetteringWithReferences), "\(style)")
        }
        let photo = try ProfilePreset.styledPrompt("the man in image 1", style: .standard, task: .create, hasReferences: true)
        XCTAssertFalse(photo.contains(ProfilePreset.noLetteringWithReferences))
        XCTAssertEqual(ProfilePreset.noLetteringWithReferences, "no speech bubbles, no captions, no text")
    }
}
