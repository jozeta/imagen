import CoreGraphics
import Foundation
@testable import ImagenCore
@testable import ImagenEngineCoreML
import XCTest

/// LaMa on this Mac through `CoreMLInpaintEngine`, opt-in:
///
///     IMAGEN_MLX_TESTS=1 IMAGEN_LAMA_PACKAGE=<LaMa.mlpackage> IMAGEN_CHECK_SOURCE=<photo> \
///         IMAGEN_CHECK_RECT=x0,y0,x1,y1 swift test --filter LaMaGPUTests
///
/// Downloads nothing: the pinned package's files (`IMAGEN_LAMA_PACKAGE`, or LaMa installed under `IMAGEN_MODELS_ROOT`)
/// are hard-linked into a temporary models folder and checked against the catalog's SHA-256 as the app does. Fills the
/// rectangle (pixels, origin top left) and writes `l-remove.png` beside the source.
final class LaMaGPUTests: XCTestCase {
    private let environment = ProcessInfo.processInfo.environment
    private let catalog = ModelCatalog.bundled
    private var root: URL?

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testFillsTheRectangle() async throws {
        try XCTSkipUnless(environment["IMAGEN_MLX_TESTS"] == "1", "GPU tests are opt-in: set IMAGEN_MLX_TESTS=1")
        let sourcePath = try XCTUnwrap(environment["IMAGEN_CHECK_SOURCE"], "IMAGEN_CHECK_SOURCE")
        let rect = try XCTUnwrap(environment["IMAGEN_CHECK_RECT"]?.split(separator: ",").compactMap { Double($0) })
        XCTAssertEqual(rect.count, 4)
        let variant = try XCTUnwrap(catalog.variant(id: "lama"))
        let component = try XCTUnwrap(catalog.components(of: variant).first)
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-lama-\(UUID().uuidString)")
        root = temporary
        let package = environment["IMAGEN_LAMA_PACKAGE"].map { URL(fileURLWithPath: $0) }
            ?? (environment["IMAGEN_MODELS_ROOT"].map { URL(fileURLWithPath: $0) } ?? ModelStore.defaultRoot)
                .appendingPathComponent(component.installPath).appendingPathComponent("LaMa.mlpackage")
        try ModelRootLink.link(package, into: temporary.appendingPathComponent(component.installPath)
            .appendingPathComponent("LaMa.mlpackage"))
        let store = ModelStore(root: temporary)
        // Hashed against the catalog as a download is, then stamped.
        for file in component.files {
            let url = store.directory(for: component).appendingPathComponent(file.path)
            XCTAssertEqual(try ModelCheck.sha256(ofFileAt: url) { _ in }, file.sha256, file.path)
        }
        try store.writeVerifiedMarker(for: component)
        XCTAssertTrue(store.isInstalled(variant, in: catalog))

        let source = try ImageLoader.load(URL(fileURLWithPath: sourcePath))
        let mask = try XCTUnwrap(Self.mask(width: source.width, height: source.height,
                                           rect: CGRect(x: rect[0], y: rect[1], width: rect[2] - rect[0],
                                                        height: rect[3] - rect[1])))
        let engine = CoreMLInpaintEngine(catalog: catalog)
        let started = Date()
        let result = try await engine.inpaint(InpaintRequest(variant: variant, modelDirectory: temporary, image: source,
                                                             mask: mask))
        print("LAMA first fill \(Date().timeIntervalSince(started)) s")
        let again = Date()
        _ = try await engine.inpaint(InpaintRequest(variant: variant, modelDirectory: temporary, image: source, mask: mask))
        print("LAMA second fill \(Date().timeIntervalSince(again)) s")
        XCTAssertEqual(result.width, source.width)
        let output = URL(fileURLWithPath: sourcePath).deletingLastPathComponent().appendingPathComponent("l-remove.png")
        try ImageExporter.writePNG(result, to: output)
    }

    /// White over the rectangle (origin top left), black elsewhere.
    private static func mask(width: Int, height: Int, rect: CGRect) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
        return context.makeImage()
    }
}
