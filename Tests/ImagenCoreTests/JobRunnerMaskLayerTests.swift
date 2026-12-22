import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// A Replace whose mask is a selected region: cropped around the dilated region and blended back like a brushed one.
extension JobRunnerTests {
    func testAReplaceWithARegionCropsAroundTheDilatedRegionAndBlends() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine(.solid(red: 1, green: 0, blue: 0))
        let (runner, _) = makeRunner(fixture, engine: engine)
        let size = CGSize(width: 3000, height: 2000)
        let source = Self.solid(3000, 2000, red: 0, green: 0, blue: 1)
        let region = try MaskLayerTests.region(size) { (110..<146).contains($0) && (110..<146).contains($1) }

        let request = JobRequest(task: .replace, style: .standard, prompt: "a small wooden boat", source: source,
                                 maskLayers: [.region(region, erases: false)], seed: 1)
        let url = try await runner.run(request) { _ in }

        let saved = try ImageLoader.load(url)
        XCTAssertEqual([saved.width, saved.height], [3000, 2000])
        XCTAssertEqual(pixel(saved, 10, 10), pixel(source, 10, 10))
        XCTAssertEqual(pixel(saved, 1500, 1000), [255, 0, 0, 255], "inside the region: the patch")

        let dilation = RegionMask.dilation(forLongSide: 3000)
        let mask = try Mask.render([MaskLayer.region(region, erases: false)], size: size)
        let bounds = try XCTUnwrap(Mask.bounds(of: mask))
        let raster = region.rasterize(width: 3000, height: 2000, dilation: 0)
        let lit = raster.indices.filter { raster[$0] == 255 }
        let undilatedMinX = try XCTUnwrap(lit.map { $0 % 3000 }.min())
        XCTAssertEqual(Int(bounds.minX), undilatedMinX - dilation, "the mask is the dilated region")
        let crop = Compositor.cropRect(maskBounds: bounds, imageSize: size)
        let modelSize = Compositor.modelSize(for: crop.size, side: 1536)
        let sentRequests = await engine.requests
        let sent = try XCTUnwrap(sentRequests.first)
        XCTAssertEqual([sent.width, sent.height], [Int(modelSize.width), Int(modelSize.height)])
        guard case let .inpaint(_, sentMask) = sent.input else { return XCTFail("Expected an inpaint input") }
        XCTAssertEqual(pixel(sentMask, sent.width / 2, sent.height / 2)[0], 255)
        XCTAssertEqual(pixel(sentMask, 0, 0)[0], 0)
    }
}
