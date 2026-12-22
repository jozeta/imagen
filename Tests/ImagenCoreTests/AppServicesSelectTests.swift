import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Click-to-select in the app's services: its availability, and clicks through the current runner.
extension AppServicesTests {
    func testTheStudioKnowsWhetherClickToSelectIsAvailable() throws {
        let services = makeServices(try makeFixture())
        XCTAssertEqual(services.studio.availability[.select], .unavailable(.notAvailableYet),
                       "the fixture catalog has no segmenter")
    }

    /// The studio's clicks go through the current runner, and every rebuilt runner keeps the one segmenter (its loaded
    /// model and kept encoding survive a settings change).
    func testEveryRunnerClicksWithTheSameSegmenter() async throws {
        let fixture = try makeSelectFixture()
        try installComponent("c-sam", in: fixture)
        let segmenter = FakeSegmentEngine()
        let services = makeServices(fixture, segmenter: segmenter)
        let select = try XCTUnwrap(services.studio.selectRun)
        let image = JobRunnerTests.solid(64, 64, red: 1, green: 0, blue: 0)
        let key = UUID()

        _ = try await select(image, key, CGPoint(x: 3, y: 4))
        try services.setOutputFolder(try folder("Elsewhere"))
        services.setChosenTier(.small)
        _ = try await select(image, key, nil)
        _ = try await select(image, key, CGPoint(x: 5, y: 6))

        let requests = await segmenter.requests
        let prepared = await segmenter.prepared
        XCTAssertEqual(requests.map(\.point), [CGPoint(x: 3, y: 4), CGPoint(x: 5, y: 6)])
        XCTAssertEqual(prepared.map(\.key), [key], "a nil point is a warm-up")
        XCTAssertEqual(requests.map(\.image.variant.id), ["sam2-1-tiny", "sam2-1-tiny"])
    }
}
