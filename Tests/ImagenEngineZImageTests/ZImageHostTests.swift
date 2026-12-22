import Darwin
import CoreGraphics
import Foundation
@testable import ImagenCore
@testable import ImagenEngineZImage
import XCTest

/// The Z-Image host's own rules, with a fake in place of the vendored core: no GPU and no models needed.
final class ZImageHostTests: XCTestCase {
    func testRunsCreateWithEightStepsAndTheSeed() async throws {
        let models = try ZImageTestModels(self)
        let factory = FakeZImageFactory()
        let host = ZImageHost(catalog: models.catalog, factory: factory.make)
        let seen = ProgressValues()

        let image = try await host.run(models.request(width: 64, height: 32), progress: { seen.append($0) })

        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 32)
        let driver = try XCTUnwrap(factory.made.first)
        XCTAssertEqual(driver.loads, [models.snapshot.standardizedFileURL])
        XCTAssertEqual(driver.calls, ["a lighthouse 64x32 steps 8 seed 7"])
        XCTAssertEqual(seen.all.last, 1)
        XCTAssertEqual(seen.all.count, 8)
    }

    /// The variant's quantization says how the bf16 transformer is loaded: 4-bit, 8-bit, or left at bf16.
    func testLoadsTheTransformerAtTheVariantsPrecision() async throws {
        for (quantization, bits) in [(Quantization.q4, 4), (.q8, 8), (.bf16, nil)] as [(Quantization, Int?)] {
            let models = try ZImageTestModels(self, quantization: quantization)
            let factory = FakeZImageFactory()
            let host = ZImageHost(catalog: models.catalog, factory: factory.make)
            _ = try await host.run(models.request(), progress: { _ in })
            XCTAssertEqual(try XCTUnwrap(factory.made.first).loadBits, [bits], "\(quantization)")
        }
    }

    func testRefusesImageInput() async throws {
        let models = try ZImageTestModels(self)
        let factory = FakeZImageFactory()
        let host = ZImageHost(catalog: models.catalog, factory: factory.make)
        let image = try XCTUnwrap(ZImageTestModels.blank(64, 64))
        let inputs: [EngineInput] = [.instruct(image: image), .reference(images: [image]),
                                     .extend(canvas: image, mask: image, reference: image)]
        for input in inputs {
            do {
                _ = try await host.run(models.request(input: input), progress: { _ in })
                XCTFail("expected unsupported for \(input)")
            } catch {
                XCTAssertEqual(error as? ZImageEngineError, .unsupported)
            }
        }
        XCTAssertTrue(factory.made.isEmpty)
    }

    /// Uncensored Replace: the crop goes through image to image at `ZImageHost.replaceStrength`; the mask is the job's
    /// (it blends the result back), so the engine never sees it.
    func testInpaintRunsImageToImageOnTheCrop() async throws {
        let models = try ZImageTestModels(self)
        let factory = FakeZImageFactory()
        let host = ZImageHost(catalog: models.catalog, factory: factory.make)
        let crop = try XCTUnwrap(ZImageTestModels.blank(64, 32))
        let image = try await host.run(models.request(input: .inpaint(image: crop, mask: crop), width: 64, height: 32),
                                       progress: { _ in })
        XCTAssertEqual(image.width, 64)
        let generation = try XCTUnwrap(factory.made.first?.generations.first)
        XCTAssertEqual(generation.source, crop)
        XCTAssertEqual(generation.strength, 0.8)
        XCTAssertEqual(ZImageHost.replaceStrength, 0.8)
        // Text to image has none.
        _ = try await host.run(models.request(), progress: { _ in })
        XCTAssertNil(try XCTUnwrap(factory.made.first?.generations.last).source)
    }

    func testMissingModelThrowsBeforeAnyDriverIsMade() async throws {
        let models = try ZImageTestModels(self, installed: false)
        let factory = FakeZImageFactory()
        let host = ZImageHost(catalog: models.catalog, factory: factory.make)
        do {
            _ = try await host.run(models.request(), progress: { _ in })
            XCTFail("expected modelsMissing")
        } catch {
            XCTAssertEqual(error as? ZImageEngineError, .modelsMissing(variantID: models.variant.id))
            XCTAssertTrue((error as? EngineFailure)?.isModelMissing == true)
        }
        XCTAssertTrue(factory.made.isEmpty)
    }

    func testRefusesAFolderWithAnUnexpectedFile() async throws {
        let models = try ZImageTestModels(self)
        try Data("x".utf8).write(to: models.snapshot.appendingPathComponent("transformer/extra.safetensors"))
        let factory = FakeZImageFactory()
        let host = ZImageHost(catalog: models.catalog, factory: factory.make)
        do {
            _ = try await host.run(models.request(), progress: { _ in })
            XCTFail("expected unexpectedFile")
        } catch {
            XCTAssertEqual(error as? ZImageEngineError,
                           .unexpectedFile(variantID: models.variant.id, name: "transformer/extra.safetensors"))
        }
        XCTAssertTrue(factory.made.isEmpty)
    }

    /// The package loads every `*.safetensors` in a folder, AppleDouble `._*` names included, so those are refused here
    /// even though the shared folder check lets macOS's own files through.
    func testRefusesAnAppleDoubleWeightsFile() async throws {
        let models = try ZImageTestModels(self)
        try Data("x".utf8).write(to: models.snapshot.appendingPathComponent("transformer/._extra.safetensors"))
        let factory = FakeZImageFactory()
        let host = ZImageHost(catalog: models.catalog, factory: factory.make)
        do {
            _ = try await host.run(models.request(), progress: { _ in })
            XCTFail("expected unexpectedFile")
        } catch {
            XCTAssertEqual(error as? ZImageEngineError,
                           .unexpectedFile(variantID: models.variant.id, name: "transformer/._extra.safetensors"))
        }
        XCTAssertTrue(factory.made.isEmpty)
    }

    /// A volume that reports no entry types is walked with `lstat`; a link is never followed.
    func testAnUnknownEntryTypeIsLookedUp() throws {
        let models = try ZImageTestModels(self)
        let folder = models.snapshot.appendingPathComponent("transformer")
        XCTAssertTrue(ZImageHost.isFolder(type: Int32(DT_UNKNOWN), at: folder))
        XCTAssertFalse(ZImageHost.isFolder(type: Int32(DT_UNKNOWN), at: folder.appendingPathComponent("nothing")))
        let link = models.snapshot.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        XCTAssertFalse(ZImageHost.isFolder(type: Int32(DT_UNKNOWN), at: link))
    }

    func testKeepsTheModelBetweenRunsAndReportsIt() async throws {
        let models = try ZImageTestModels(self)
        let factory = FakeZImageFactory()
        let host = ZImageHost(catalog: models.catalog, factory: factory.make)
        let none = await host.heldModel()
        XCTAssertNil(none)

        _ = try await host.run(models.request(), progress: { _ in })
        _ = try await host.run(models.request(), progress: { _ in })

        XCTAssertEqual(factory.made.count, 1)
        XCTAssertEqual(factory.made.first?.calls.count, 2)
        let held = await host.heldModel()
        XCTAssertEqual(held, HeldModel(variantID: models.variant.id, modelsRoot: models.store.root, bytes: 1234))
    }

    func testReleaseMemoryUnloads() async throws {
        let models = try ZImageTestModels(self)
        let factory = FakeZImageFactory()
        let host = ZImageHost(catalog: models.catalog, factory: factory.make)
        _ = try await host.run(models.request(), progress: { _ in })

        await host.releaseMemory()

        XCTAssertEqual(factory.made.first?.unloads, 1)
        let held = await host.heldModel()
        XCTAssertNil(held)
        _ = try await host.run(models.request(), progress: { _ in })
        XCTAssertEqual(factory.made.count, 2, "a fresh load after a release")
    }

    func testCancelBetweenStepsUnloads() async throws {
        let models = try ZImageTestModels(self)
        let factory = FakeZImageFactory(cancelAtStep: 3)
        let host = ZImageHost(catalog: models.catalog, factory: factory.make)
        // The fake cancels its own run's Task at step 3, as the user's Stop would mid-run.
        let task = Task { try await host.run(models.request(), progress: { _ in }) }

        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertEqual(factory.made.first?.unloads, 1)
        XCTAssertLessThan(factory.made.first?.stepsRun ?? 99, 8)
        let held = await host.heldModel()
        XCTAssertNil(held)
    }

    func testAFailedLoadLeavesNothingLoaded() async throws {
        let models = try ZImageTestModels(self)
        let factory = FakeZImageFactory(failLoad: true)
        let host = ZImageHost(catalog: models.catalog, factory: factory.make)
        do {
            _ = try await host.run(models.request(), progress: { _ in })
            XCTFail("expected the load to fail")
        } catch {
            XCTAssertEqual(error as? FakeZImageError, .loadFailed)
        }
        XCTAssertEqual(factory.made.first?.unloads, 1)
        let held = await host.heldModel()
        XCTAssertNil(held)
    }

    func testImproveIsUnsupported() async throws {
        let models = try ZImageTestModels(self)
        let engine = ZImageEngine(catalog: models.catalog)
        let request = ImproveRequest(variant: models.variant, modelDirectory: models.store.root, systemPrompt: "s",
                                     prompt: "p", maxTokens: 10, seed: 1)
        do {
            _ = try await engine.improve(request) { _ in true }
            XCTFail("expected unsupported")
        } catch {
            XCTAssertEqual(error as? ZImageEngineError, .unsupported)
        }
    }

    func testTheBundledVariantsFolderPassesTheCheck() throws {
        // The catalog's own file list, installed as a download leaves it, holds nothing the check refuses.
        let catalog = ModelCatalog.bundled
        let variant = try XCTUnwrap(catalog.variants.first(where: \.isAdult))
        let component = try XCTUnwrap(catalog.components(of: variant).first)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("zimage-bundled-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(root: root)
        let directory = store.directory(for: component)
        for file in component.installedFiles {
            let url = directory.appendingPathComponent(file.installRelativePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        XCTAssertNil(ModelFolderCheck.unexpectedEntry(in: directory, component: component))
    }
}

/// The driver's own pure parts: the pixel conversion and the scheduler config.
final class ZImagePackageDriverTests: XCTestCase {
    func testRGBBecomesAnImageOfTheSameSize() throws {
        let image = try XCTUnwrap(ZImagePackageDriver.image(rgb: [255, 0, 0, 0, 255, 0], width: 2, height: 1))
        XCTAssertEqual(image.width, 2)
        XCTAssertEqual(image.height, 1)
        XCTAssertNil(ZImagePackageDriver.image(rgb: [], width: 2, height: 1), "a cancelled run's empty pixels")
        XCTAssertNil(ZImagePackageDriver.image(rgb: [1, 2, 3], width: 2, height: 1))
    }

    func testSchedulerShiftComesFromTheSnapshot() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zimage-sched-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(ZImagePackageDriver.schedulerConfig(folder).shift, 3.0, "Turbo's when the file is missing")
        let scheduler = folder.appendingPathComponent("scheduler")
        try FileManager.default.createDirectory(at: scheduler, withIntermediateDirectories: true)
        try Data(#"{"shift": 6.0, "use_dynamic_shifting": true}"#.utf8)
            .write(to: scheduler.appendingPathComponent("scheduler_config.json"))
        let config = ZImagePackageDriver.schedulerConfig(folder)
        XCTAssertEqual(config.shift, 6.0)
        XCTAssertTrue(config.dynamic)
    }
}
