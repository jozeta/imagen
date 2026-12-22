import Foundation
@testable import ImagenCore
import XCTest
@testable import ImagenEngineMLX

/// Only weights imagen installed and checked reach the package.
final class PipelineHostExportTests: XCTestCase {
    /// The package loads a `mlx-prequantized/` export it finds beside the weights in place of them, unhashed: a model
    /// folder holding one (a folder, a file or a link, dangling or not) is refused before the package is touched.
    func testAPrequantizedExportBesideTheWeightsIsRefused() async throws {
        for kind in ["folder", "file", "link"] {
            let models = try EngineTestModels(self)
            let transformer = try XCTUnwrap(models.catalog.components(of: models.variant).first { $0.role == .transformer })
            let export = models.store.directory(for: transformer).appendingPathComponent("mlx-prequantized")
            switch kind {
            case "folder": try FileManager.default.createDirectory(at: export, withIntermediateDirectories: false)
            case "file": try Data("x".utf8).write(to: export)
            default: try FileManager.default.createSymbolicLink(atPath: export.path, withDestinationPath: "/nonexistent")
            }
            let factory = FakeFactory()
            let host = PipelineHost(catalog: models.catalog, factory: { try factory.make($0) })
            do {
                _ = try await host.run(models.request(.text), progress: { _ in })
                XCTFail("expected a refusal (\(kind))")
            } catch let error as MLXEngineError {
                XCTAssertEqual(error, .unverifiedExport(variantID: models.variant.id), kind)
            }
            XCTAssertEqual(factory.made, [], kind)
        }
    }
}
