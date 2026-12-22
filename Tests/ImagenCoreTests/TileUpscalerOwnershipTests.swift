import CoreGraphics
import XCTest
@testable import ImagenCore

/// The output buffer is freed exactly once, whether its image is made or not.
final class TileUpscalerOwnershipTests: XCTestCase {
    final class Releases: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func add() { lock.withLock { count += 1 } }
    }

    func testAnImageThatCantBeMadeFreesTheBufferOnce() {
        let releases = Releases()
        let buffer = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 4 * 4 * 4)
        buffer.initialize(repeating: 255)
        let image = TileUpscaler.image(owning: buffer, width: 4, height: 4, makeImage: { _, _, _ in nil },
                                       released: releases.add)
        XCTAssertNil(image)
        XCTAssertEqual(releases.value, 1)
    }

    func testAMadeImageFreesTheBufferWhenItGoes() {
        let releases = Releases()
        let buffer = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 4 * 4 * 4)
        buffer.initialize(repeating: 255)
        var image = TileUpscaler.image(owning: buffer, width: 4, height: 4, released: releases.add)
        XCTAssertEqual(image?.width, 4)
        XCTAssertEqual(releases.value, 0)
        image = nil
        XCTAssertEqual(releases.value, 1)
    }

    func testAWrongSizedBufferIsFreedOnce() {
        let releases = Releases()
        let buffer = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 8)
        XCTAssertNil(TileUpscaler.image(owning: buffer, width: 4, height: 4, released: releases.add))
        XCTAssertEqual(releases.value, 1)
    }

    /// The upscale itself: no image means an error, and the buffer is freed once (a second free would crash).
    func testRunWithoutAnImageThrowsAndFreesOnce() {
        let releases = Releases()
        let model = TileUpscalerTests.FakeModel()
        let source = TileUpscalerTests().pattern(64, 64)
        XCTAssertThrowsError(try TileUpscaler.upscale(source, factor: .x2, model: model, isCancelled: { false },
                                                      progress: { _ in }, makeImage: { _, _, _ in nil },
                                                      released: releases.add)) {
            XCTAssertEqual($0 as? UpscaleError, .badImage)
        }
        XCTAssertEqual(releases.value, 1)
    }
}
