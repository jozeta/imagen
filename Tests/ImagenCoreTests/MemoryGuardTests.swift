import XCTest
@testable import ImagenCore

final class MemoryGuardTests: XCTestCase {
    func gib(_ value: Int64) -> Int64 { value << 30 }

    /// A variant cloned from the bundled one, with hand-set `.create` peaks (side → GiB), built through the
    /// validating catalog initializer.
    func variant(_ id: String, _ peaksGiB: [Int: Int64]) throws -> ModelVariant {
        var base = try XCTUnwrap(ModelCatalog.bundled.variant(id: id))
        base.peaks = peaksGiB.map { PeakMemory(kind: .create, side: $0.key, bytes: gib($0.value)) }
        return try XCTUnwrap(ModelCatalog(variants: [base]).variant(id: id))
    }

    func selection(_ preferred: ModelVariant, _ fallbacks: [ModelVariant] = [], maxSide: Int) -> Selection {
        Selection(preferred: preferred, fallbacks: fallbacks, kind: .create, maxSide: maxSide)
    }

    func testLoadsPreferredAtMaxSideWhenItFits() throws {
        let bf16 = try variant("flux2-klein-4b-bf16", [2048: 47, 1536: 31])
        let decision = MemoryGuard.decide(selection(bf16, maxSide: 2048), availableBytes: gib(50))
        XCTAssertEqual(decision, .load(LoadPlan(variant: bf16, side: 2048)))
    }

    func testStepsDownSizeBeforeVariant() throws {
        let bf16 = try variant("flux2-klein-4b-bf16", [2048: 47, 1536: 31])
        let quant8 = try variant("flux2-klein-4b-q8", [2048: 20, 1536: 12])
        let decision = MemoryGuard.decide(selection(bf16, [quant8], maxSide: 2048), availableBytes: gib(40))
        XCTAssertEqual(decision, .steppedDown(to: LoadPlan(variant: bf16, side: 1536),
                                              from: LoadPlan(variant: bf16, side: 2048)))
    }

    func testStepsDownToFallbackVariant() throws {
        let bf16 = try variant("flux2-klein-4b-bf16", [2048: 40, 1536: 30, 1024: 25, 768: 20, 512: 18])
        let quant8 = try variant("flux2-klein-4b-q8", [2048: 30, 1536: 20, 1024: 14, 768: 10, 512: 8])
        let decision = MemoryGuard.decide(selection(bf16, [quant8], maxSide: 2048), availableBytes: gib(18))
        XCTAssertEqual(decision, .steppedDown(to: LoadPlan(variant: quant8, side: 1024),
                                              from: LoadPlan(variant: bf16, side: 2048)))
    }

    func testRefusesWithSmallestNeed() throws {
        let bf16 = try variant("flux2-klein-4b-bf16", [1024: 20, 768: 15, 512: 12])
        let quant8 = try variant("flux2-klein-4b-q8", [1024: 12, 768: 9, 512: 7])
        let quant4 = try variant("flux2-klein-4b-q4", [1024: 8, 768: 6, 512: 5])
        let decision = MemoryGuard.decide(selection(bf16, [quant8, quant4], maxSide: 1024), availableBytes: gib(4))
        XCTAssertEqual(decision, .refuse(neededBytes: gib(5) + gib(3), availableBytes: gib(4)))
    }

    func testHeadroomIsRespected() throws {
        let bf16 = try variant("flux2-klein-4b-bf16", [1024: 10])
        let sel = selection(bf16, maxSide: 1024)
        let need = gib(10) + gib(3)
        XCTAssertEqual(MemoryGuard.decide(sel, availableBytes: need - 1),
                       .refuse(neededBytes: need, availableBytes: need - 1))
        XCTAssertEqual(MemoryGuard.decide(sel, availableBytes: need), .load(LoadPlan(variant: bf16, side: 1024)))
        XCTAssertEqual(MemoryGuard.decide(sel, availableBytes: gib(10), headroomBytes: 0),
                       .load(LoadPlan(variant: bf16, side: 1024)))
    }

    func testMissingPeakIsSkipped() throws {
        let bf16 = try variant("flux2-klein-4b-bf16", [1536: 31])
        let decision = MemoryGuard.decide(selection(bf16, maxSide: 2048), availableBytes: gib(100))
        XCTAssertEqual(decision, .largestMeasured(LoadPlan(variant: bf16, side: 1536)))
    }

    /// The preferred variant's largest measured size doesn't fit either: that is a memory step-down, from the tier's size.
    func testBelowTheLargestMeasuredSizeIsAStepDown() throws {
        let quant8 = try variant("flux2-klein-4b-q8", [1024: 20, 768: 12])
        let decision = MemoryGuard.decide(selection(quant8, maxSide: 1536), availableBytes: gib(16))
        XCTAssertEqual(decision, .steppedDown(to: LoadPlan(variant: quant8, side: 768),
                                              from: LoadPlan(variant: quant8, side: 1536)))
    }

    func testNoMeasuredPeaksIsUnmeasured() throws {
        let bf16 = try variant("flux2-klein-4b-bf16", [:])
        XCTAssertEqual(MemoryGuard.decide(selection(bf16, maxSide: 1024), availableBytes: gib(40)), .unmeasured)
        // Peaks exist, but only for another kind of work.
        var replaceOnly = try variant("flux2-klein-4b-q8", [:])
        replaceOnly.peaks = [PeakMemory(kind: .replace, side: 1024, bytes: gib(10))]
        XCTAssertEqual(MemoryGuard.decide(selection(replaceOnly, maxSide: 1024), availableBytes: gib(40)),
                       .unmeasured)
    }

    func testLoadWhenPreferredMissingAtMaxSideButPresentBelow() throws {
        let bf16 = try variant("flux2-klein-4b-bf16", [1024: 20])
        let decision = MemoryGuard.decide(selection(bf16, maxSide: 1536), availableBytes: gib(40))
        XCTAssertEqual(decision, .largestMeasured(LoadPlan(variant: bf16, side: 1024)))
    }

    func testFallbackWithGapsSkipsMissingSides() throws {
        let bf16 = try variant("flux2-klein-4b-bf16", [2048: 47, 1024: 25])
        let quant8 = try variant("flux2-klein-4b-q8", [1536: 30, 512: 8])
        let decision = MemoryGuard.decide(selection(bf16, [quant8], maxSide: 2048), availableBytes: gib(12))
        XCTAssertEqual(decision, .steppedDown(to: LoadPlan(variant: quant8, side: 512),
                                              from: LoadPlan(variant: bf16, side: 2048)))
    }

    func testNonStandardMaxSideIsTriedFirst() throws {
        let bf16 = try variant("flux2-klein-4b-bf16", [1280: 20, 1024: 15])
        let decision = MemoryGuard.decide(selection(bf16, maxSide: 1280), availableBytes: gib(30))
        XCTAssertEqual(decision, .load(LoadPlan(variant: bf16, side: 1280)))
    }

    func testReplaceKindUsesReplacePeaks() throws {
        var quant8 = try variant("flux2-klein-4b-q8", [1024: 5])
        quant8.peaks.append(PeakMemory(kind: .replace, side: 1024, bytes: gib(20)))
        let sel = Selection(preferred: quant8, fallbacks: [], kind: .replace, maxSide: 1024)
        XCTAssertEqual(MemoryGuard.decide(sel, availableBytes: gib(22)), .refuse(neededBytes: gib(23),
                                                                                availableBytes: gib(22)))
        XCTAssertEqual(MemoryGuard.decide(sel, availableBytes: gib(23)),
                       .load(LoadPlan(variant: quant8, side: 1024)))
    }
}
