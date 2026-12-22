import CoreGraphics
import XCTest
@testable import ImagenCore

/// SAM sees the image stretched to 1024²: a click in image pixels becomes a point in that frame, x and y scaled apart.
final class SegmentGeometryTests: XCTestCase {
    func testSidesAreSAMs() {
        XCTAssertEqual(SegmentGeometry.encoderSide, 1024)
        XCTAssertEqual(SegmentGeometry.logitSide, 256)
    }

    func testThePromptPointIsInTheStretchedFrame() {
        let size = CGSize(width: 1000, height: 500)
        XCTAssertEqual(SegmentGeometry.promptPoint(CGPoint(x: 500, y: 250), imageSize: size), CGPoint(x: 512, y: 512))
        XCTAssertEqual(SegmentGeometry.promptPoint(CGPoint(x: 1000, y: 500), imageSize: size), CGPoint(x: 1024, y: 1024))
        XCTAssertEqual(SegmentGeometry.promptPoint(.zero, imageSize: size), .zero)
        XCTAssertEqual(SegmentGeometry.promptPoint(CGPoint(x: 250, y: 125), imageSize: size), CGPoint(x: 256, y: 256))
        XCTAssertEqual(SegmentGeometry.promptPoint(CGPoint(x: 1500, y: 250), imageSize: CGSize(width: 3000, height: 1000)),
                       CGPoint(x: 512, y: 256))
    }

    func testThePromptPointIsClampedToTheFrame() {
        let size = CGSize(width: 1000, height: 500)
        XCTAssertEqual(SegmentGeometry.promptPoint(CGPoint(x: -20, y: 900), imageSize: size), CGPoint(x: 0, y: 1024))
        XCTAssertEqual(SegmentGeometry.promptPoint(CGPoint(x: 2000, y: -1), imageSize: size), CGPoint(x: 1024, y: 0))
    }

    func testTheClickedLogitCell() {
        let size = CGSize(width: 3000, height: 1000)
        XCTAssertEqual(SegmentGeometry.logitCell(CGPoint(x: 1500, y: 500), imageSize: size).column, 128)
        XCTAssertEqual(SegmentGeometry.logitCell(CGPoint(x: 1500, y: 500), imageSize: size).row, 128)
        XCTAssertEqual(SegmentGeometry.logitCell(CGPoint(x: 3000, y: 1000), imageSize: size).column, 255)
        XCTAssertEqual(SegmentGeometry.logitCell(CGPoint(x: -5, y: 0), imageSize: size).column, 0)
    }
}
