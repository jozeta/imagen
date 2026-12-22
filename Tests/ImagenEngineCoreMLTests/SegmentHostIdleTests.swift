import CoreGraphics
import Foundation
@testable import ImagenCore
@testable import ImagenEngineCoreML
import XCTest

extension CoreMLSegmentEngineTests {
    /// `waitUntilIdle` returns only after a cancelled warm-up's encode, which Core ML doesn't stop, has finished.
    func testWaitingUntilIdleOutlastsACancelledWarmUp() async throws {
        let engine = engine(), opened = image(UUID())
        let started = DispatchSemaphore(value: 0), proceed = DispatchSemaphore(value: 0)
        log.onEncode = {
            started.signal()
            proceed.wait()
        }
        let warmUp = Task { try await engine.prepare(opened) }
        await Task.detached { started.wait() }.value
        warmUp.cancel()
        let idle = Flag()
        let waiter = Task {
            await engine.waitUntilIdle()
            idle.set()
        }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(idle.value, "returned while SAM was still encoding")
        proceed.signal()
        await waiter.value
        XCTAssertTrue(idle.value)
        XCTAssertEqual(log.encodes, 1)
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false
    var value: Bool { lock.withLock { isSet } }
    func set() { lock.withLock { isSet = true } }
}
