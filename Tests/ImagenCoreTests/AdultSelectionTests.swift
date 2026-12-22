import XCTest
@testable import ImagenCore

/// Adult styles run on Z-Image alone and ordinary styles never do; Z-Image does Generate Image only.
final class AdultSelectionTests: XCTestCase {
    static let zImage = "zimage-turbo"
    static let allInstalled: Set<String> = Set(ModelCatalog.bundled.variants.map(\.id))

    func testAdultStyleUsesZImageOnly() throws {
        for style in StyleGroup.adult.styles {
            let selection = try ModelSelector.select(style: style, task: .create, tier: .xlarge, catalog: .bundled,
                                                     installed: Self.allInstalled)
            // The best Z-Image that fits at 64 GB (Beyond Reality for photos, else Turbo bf16), other Z-Images next;
            // never a FLUX fallback.
            XCTAssertEqual(selection.preferred.id, style == .adultPhoto ? "zimage-beyond-reality" : "zimage-turbo-bf16")
            XCTAssertEqual(selection.fallbacks.last?.id, Self.zImage, "4-bit last: \(style)")
            XCTAssertTrue(([selection.preferred] + selection.fallbacks).allSatisfy { $0.engine == .zImage },
                          "no FLUX fallback for \(style)")
        }
    }

    func testOrdinaryStyleNeverUsesZImage() throws {
        for style in Style.allCases where !style.isAdult {
            XCTAssertThrowsError(try ModelSelector.select(style: style, task: .create, tier: .xlarge, catalog: .bundled,
                                                          installed: [Self.zImage])) {
                XCTAssertEqual($0 as? SelectionError, .notInstalled(.create), "\(style)")
            }
            let selection = try ModelSelector.select(style: style, task: .create, tier: .xlarge, catalog: .bundled,
                                                     installed: Self.allInstalled)
            XCTAssertFalse(([selection.preferred] + selection.fallbacks).contains(where: \.isAdult), "\(style)")
        }
    }

    func testAdultStyleRefusesEveryOtherTask() {
        // Replace is allowed (on a proven image, the job checks): `UncensoredReplaceTests`.
        for task in ImageTask.allCases where ![.create, .replace].contains(task) && task.engine == .flux2 {
            XCTAssertThrowsError(try ModelSelector.select(style: .adultPhoto, task: task, tier: .xlarge,
                                                          catalog: .bundled, installed: Self.allInstalled)) {
                XCTAssertEqual($0 as? SelectionError, .featureUnavailable(task), "\(task)")
            }
        }
        XCTAssertThrowsError(try ModelSelector.select(style: .adultPhoto, task: .create, kind: .reference, tier: .xlarge,
                                                      catalog: .bundled, installed: Self.allInstalled)) {
            XCTAssertEqual($0 as? SelectionError, .featureUnavailable(.create), "no reference images")
        }
    }

    /// Upscale and Select run their own engines and ignore the style: an Adult style left chosen doesn't block them.
    func testUpscaleAndSelectIgnoreAnAdultStyle() throws {
        for task in [ImageTask.upscale, .select] {
            let selection = try ModelSelector.select(style: .adultPhoto, task: task, tier: .xlarge, catalog: .bundled,
                                                     installed: Self.allInstalled)
            XCTAssertEqual(selection.preferred.engine, task.engine, "\(task)")
        }
    }

    func testAdultSidesByTier() {
        let expected: [MemoryTier: Int] = [.small: 768, .medium: 1024, .large: 1024, .xlarge: 1536]
        for (tier, side) in expected {
            XCTAssertEqual(WorkSizes.maxSide(tier: tier, kind: .create, style: .adultPhoto), side, "\(tier)")
        }
        XCTAssertNil(WorkSizes.maxSide(tier: .unsupported, kind: .create, style: .adultPhoto))
    }

    func testAdultFeatureGreysOutWithoutZImage() throws {
        XCTAssertEqual(AppFeature.adult.displayName, "Uncensored content")
        let zImage = try XCTUnwrap(ModelCatalog.bundled.variant(id: Self.zImage))
        let tier = try XCTUnwrap(WorkSizes.recommendedTier(for: zImage))
        XCTAssertEqual(FeatureAvailability.of(.adult, tier: tier, installed: [], catalog: .bundled),
                       .unavailable(.noModel(recommended: zImage)))
        XCTAssertEqual(FeatureAvailability.of(.adult, tier: tier, installed: [Self.zImage], catalog: .bundled),
                       .available(zImage))
        XCTAssertEqual(FeatureAvailability.of(.generate, tier: tier, installed: [Self.zImage], catalog: .bundled),
                       .unavailable(.noModel(recommended: try XCTUnwrap(ModelCatalog.bundled.variant(
                           id: WorkSizes.preferredVariantID(tier: tier) ?? "")))))
    }

    /// Below the memory Z-Image is meant for, Adult styles are greyed out with that reason, not offered to fail.
    func testAdultNeedsItsTier() throws {
        let zImage = try XCTUnwrap(ModelCatalog.bundled.variant(id: Self.zImage))
        let tier = try XCTUnwrap(WorkSizes.recommendedTier(for: zImage))
        for lower in MemoryTier.allCases where lower < tier && lower != .unsupported {
            XCTAssertEqual(FeatureAvailability.of(.adult, tier: lower, installed: [Self.zImage], catalog: .bundled),
                           .unavailable(.needsMoreMemory(tier)), "\(lower)")
            XCTAssertEqual(FeatureAvailability.of(.adult, tier: lower, installed: [], catalog: .bundled),
                           .unavailable(.needsMoreMemory(tier)), "\(lower), not installed")
        }
    }

    func testModelsTableHidesZImageWhenOff() {
        func ids(_ adult: Bool) -> [String] {
            ModelTable.rows(catalog: .bundled, store: ModelStore(root: URL(fileURLWithPath: "/nonexistent")),
                            physicalMemory: 64 << 30, tier: .xlarge, downloads: [:], adultContent: adult).map(\.variant.id)
        }
        XCTAssertFalse(ids(false).contains { $0.hasPrefix("zimage") }, "no Z-Image precision while off")
        XCTAssertTrue(ids(true).contains(Self.zImage))
        let row = ModelTable.rows(catalog: .bundled, store: ModelStore(root: URL(fileURLWithPath: "/nonexistent")),
                                  physicalMemory: 64 << 30, tier: .xlarge, downloads: [:], adultContent: true)
        XCTAssertEqual(row.first { $0.variant.id == Self.zImage }?.features, [.adult])
        XCTAssertFalse(row.filter { $0.variant.engine != .zImage }.contains { $0.features.contains(.adult) })
    }
}

/// The hard limits hold with every Adult style: a minor term or an age under 18 is refused before anything loads.
extension JobRunnerTests {
    func testAdultPromptWithAMinorIsRefused() async throws {
        let fixture = try makeFixture()
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)
        for style in StyleGroup.adult.styles {
            for prompt in ["nude, loli", "nude 16 year old", "erotic art of a schoolgirl"] {
                let request = JobRequest(task: .create, style: style, prompt: prompt)
                do {
                    _ = try await runner.run(request, events: { _ in })
                    XCTFail("\(style) \(prompt)")
                } catch {
                    XCTAssertEqual(error as? JobError, .contentRefused(.minors), "\(style) \(prompt)")
                }
            }
        }
        let calls = await engine.requests.count
        XCTAssertEqual(calls, 0)
    }
}

extension AdultSelectionTests {
    @MainActor
    func testNeedsMoreMemorySaysHowMuch() {
        XCTAssertEqual(StudioState.unavailableMessage(.adult, reason: .needsMoreMemory(.medium), downloadBytes: 0),
                       "Uncensored content needs a Mac with at least 24 GB of memory.")
        XCTAssertEqual(StudioState.message(for: .selection(.needsMoreMemory(.large))),
                       "This needs a Mac with at least 48 GB of memory.")
    }
}

/// Adult styles make images from text only: references, or any edit, are refused with that reason before anything
/// loads.
extension JobRunnerTests {
    func testAdultVariantWithAReferenceIsRefused() async throws {
        let fixture = try makeFixture()
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine)
        let image = Self.solid(64, 64, red: 0, green: 0, blue: 1)
        let requests = [
            JobRequest(task: .create, style: .adultPhoto, prompt: "a woman on a beach", references: [image]),
            JobRequest(task: .instruct, style: .adultPainting, prompt: "make it night", source: image),
        ]
        for request in requests {
            do {
                _ = try await runner.run(request, events: { _ in })
                XCTFail("\(request.task)")
            } catch {
                XCTAssertEqual(error as? JobError, .adultTextOnly, "\(request.task)")
            }
        }
        let message = await StudioState.message(for: .adultTextOnly)
        XCTAssertEqual(message, "Uncensored styles make images from text only.")
        let calls = await engine.requests.count
        XCTAssertEqual(calls, 0)
    }
}
