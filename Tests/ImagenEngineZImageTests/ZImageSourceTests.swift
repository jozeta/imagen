import XCTest
@testable import ImagenEngineZImage

final class ZImageSourceTests: XCTestCase {
    func testTheVendoredRevisionIsPinned() {
        XCTAssertEqual(ZImageSource.revision.count, 40)
    }
}
