import CoreGraphics
import XCTest
@testable import ImagenCore

/// Extend's layouts: the final canvas, the work canvas the model gets, where the image sits in each, and the passes.
final class ExtendGeometryTests: XCTestCase {
    private func plan(_ width: CGFloat, _ height: CGFloat, _ layout: ExtendLayout, side: Int = 1024,
                      file: StaticString = #filePath, line: UInt = #line) throws -> ExtendGeometry {
        switch ExtendGeometry.plan(source: CGSize(width: width, height: height), layout: layout, side: side) {
        case let .success(geometry):
            assertInvariants(geometry, layout: layout, side: side, file: file, line: line)
            return geometry
        case let .failure(reason):
            XCTFail("\(layout) on \(width) × \(height) is unavailable: \(reason)", file: file, line: line)
            throw reason
        }
    }

    private func reason(_ width: CGFloat, _ height: CGFloat, _ layout: ExtendLayout, side: Int = 1024) -> ExtendUnavailable? {
        if case let .failure(reason) = ExtendGeometry.plan(source: CGSize(width: width, height: height), layout: layout,
                                                           side: side) {
            return reason
        }
        return nil
    }

    /// What every plan must hold, whatever the source.
    private func assertInvariants(_ geometry: ExtendGeometry, layout: ExtendLayout, side: Int,
                                  file: StaticString, line: UInt) {
        let work = geometry.workCanvas, rect = geometry.workSourceRect
        for length in [work.width, work.height] {
            XCTAssertEqual(Int(length) % 32, 0, "work sides are multiples of 32", file: file, line: line)
            XCTAssertLessThanOrEqual(Int(length), side, "work sides stay within the side", file: file, line: line)
        }
        XCTAssertEqual(rect, rect.integral, "the work source sits on whole pixels", file: file, line: line)
        XCTAssertTrue(CGRect(origin: .zero, size: work).contains(rect), "the work source is inside the work canvas",
                      file: file, line: line)
        XCTAssertEqual(geometry.originalRect, geometry.originalRect.integral, file: file, line: line)
        XCTAssertTrue(CGRect(origin: .zero, size: geometry.finalSize).contains(geometry.originalRect), file: file,
                      line: line)
        XCTAssertLessThanOrEqual(geometry.finalSize.width * geometry.finalSize.height,
                                 CGFloat(ExtendGeometry.maxOutputPixels), file: file, line: line)
        for pass in geometry.passes {
            XCTAssertGreaterThanOrEqual(min(pass.canvas.width, pass.canvas.height), CGFloat(Compositor.minimumModelSide),
                                        "every canvas the model gets is a model size", file: file, line: line)
        }
        XCTAssertEqual(geometry.ramp, 32, file: file, line: line)
        XCTAssertGreaterThanOrEqual(min(rect.width, rect.height), 64, "the work source is at least 64 px", file: file,
                                    line: line)
        // Strips: at least 1 px on the sides that grow, none on the others (over all passes).
        let growing = geometry.passes.reduce(into: Set<ExtendEdge>()) { $0.formUnion($1.growing) }
        let strips: [ExtendEdge: CGFloat] = [.left: rect.minX, .right: work.width - rect.maxX,
                                             .top: rect.minY, .bottom: work.height - rect.maxY]
        for (edge, strip) in strips {
            if growing.contains(edge) {
                XCTAssertGreaterThanOrEqual(strip, 1, "\(edge) grows", file: file, line: line)
            } else {
                XCTAssertEqual(strip, 0, "\(edge) doesn't grow", file: file, line: line)
            }
        }
        // The final aspect is within 32 work px of the preset's.
        switch layout {
        case .wider: XCTAssertLessThanOrEqual(abs(work.width - work.height * 16 / 9), 32, file: file, line: line)
        case .taller: XCTAssertLessThanOrEqual(abs(work.height - work.width * 16 / 9), 32, file: file, line: line)
        case .square: XCTAssertLessThanOrEqual(abs(work.width - work.height), 32, file: file, line: line)
        case .zoomOut:
            XCTAssertLessThanOrEqual(abs(work.width - rect.width * 1.5), 32, file: file, line: line)
            XCTAssertLessThanOrEqual(abs(work.height - rect.height * 1.5), 32, file: file, line: line)
        }
        // Every pass's source lies inside its canvas, and the last pass's canvas is the work canvas.
        for pass in geometry.passes {
            XCTAssertTrue(CGRect(origin: .zero, size: pass.canvas).contains(pass.sourceRect), file: file, line: line)
            XCTAssertEqual(pass.sourceRect, pass.sourceRect.integral, file: file, line: line)
        }
        XCTAssertEqual(geometry.passes.last?.canvas, work, file: file, line: line)
    }

    // MARK: - Layouts

    func testNames() {
        XCTAssertEqual(ExtendLayout.allCases.map(\.displayName), ["Wider 16:9", "Taller 9:16", "Square", "Zoom out"])
        XCTAssertEqual(ExtendLayout.allCases.map(\.rawValue), ["wider", "taller", "square", "zoomOut"])
    }

    func testWiderOnASquare() throws {
        let geometry = try plan(1024, 1024, .wider)
        XCTAssertEqual(geometry.workCanvas, CGSize(width: 1024, height: 576))
        XCTAssertEqual(geometry.workSourceRect, CGRect(x: 224, y: 0, width: 576, height: 576))
        XCTAssertEqual(geometry.scale, 0.5625, accuracy: 1e-9)
        XCTAssertEqual(geometry.finalSize.height, 1024)
        XCTAssertEqual(geometry.finalSize.width, 1820, accuracy: 1)
        // Centred: the strips on both sides differ by at most a pixel.
        let original = geometry.originalRect
        XCTAssertEqual(original.size, CGSize(width: 1024, height: 1024))
        XCTAssertLessThanOrEqual(abs(original.minX - (geometry.finalSize.width - original.maxX)), 1)
        XCTAssertEqual(geometry.passes.count, 1)
        XCTAssertEqual(geometry.passes[0].growing, [.left, .right])
        XCTAssertEqual(geometry.passes[0].canvas, geometry.workCanvas)
        XCTAssertEqual(geometry.passes[0].sourceRect, geometry.workSourceRect)
    }

    func testTallerAndSquareOnLandscapeAndPortrait() throws {
        let taller = try plan(1920, 1080, .taller)
        XCTAssertEqual(taller.passes.map(\.growing), [[.top, .bottom]])
        XCTAssertEqual(taller.finalSize.width, 1920)
        XCTAssertEqual(taller.originalRect.size, CGSize(width: 1920, height: 1080))
        XCTAssertEqual(taller.workCanvas.height, 1024)

        let squareFromLandscape = try plan(1920, 1080, .square)
        XCTAssertEqual(squareFromLandscape.passes.map(\.growing), [[.top, .bottom]])
        XCTAssertEqual(squareFromLandscape.finalSize.width, 1920)

        let wider = try plan(1080, 1920, .wider)
        XCTAssertEqual(wider.passes.map(\.growing), [[.left, .right]])
        XCTAssertEqual(wider.finalSize.height, 1920)

        let squareFromPortrait = try plan(1080, 1920, .square)
        XCTAssertEqual(squareFromPortrait.passes.map(\.growing), [[.left, .right]])
        XCTAssertEqual(squareFromPortrait.workCanvas, CGSize(width: 1024, height: 1024))
    }

    func testALayoutThatWouldNotGrowTheImageIsUnavailable() {
        XCTAssertEqual(reason(1920, 1080, .wider), .alreadyThatShape)
        XCTAssertEqual(reason(2000, 1000, .wider), .alreadyThatShape)
        XCTAssertEqual(reason(1080, 1920, .taller), .alreadyThatShape)
        XCTAssertEqual(reason(1024, 1024, .square), .alreadyThatShape)
        XCTAssertEqual(reason(1023, 1024, .square), .alreadyThatShape, "under 2 % growth")
        XCTAssertNil(reason(1000, 1024, .square), "2.4 % growth")
    }

    func testZoomOutRunsInTwoPasses() throws {
        let geometry = try plan(1024, 1024, .zoomOut)
        XCTAssertEqual(geometry.workCanvas, CGSize(width: 1024, height: 1024))
        XCTAssertEqual(geometry.workSourceRect.size, CGSize(width: 672, height: 672))
        XCTAssertEqual(geometry.passes.map(\.growing), [[.left, .right], [.top, .bottom]])
        let first = geometry.passes[0], second = geometry.passes[1]
        // Pass 1 grows the sides at the source's height; pass 2 grows pass 1's output up and down.
        XCTAssertEqual(first.canvas, CGSize(width: 1024, height: 672))
        XCTAssertEqual(first.sourceRect, CGRect(x: geometry.workSourceRect.minX, y: 0, width: 672, height: 672))
        XCTAssertEqual(second.canvas, geometry.workCanvas)
        XCTAssertEqual(second.sourceRect, CGRect(x: 0, y: geometry.workSourceRect.minY, width: 1024, height: 672))
        XCTAssertEqual(geometry.finalSize.width, 1024 * 1.5, accuracy: 32 / geometry.scale)
        XCTAssertEqual(geometry.originalRect.size, CGSize(width: 1024, height: 1024))
        XCTAssertEqual(Int(first.canvas.height) % 32, 0, "every pass's canvas is a model size")
    }

    func testAPanorama() throws {
        XCTAssertEqual(reason(2000, 200, .taller), .imageTooThin)
        XCTAssertEqual(reason(2000, 200, .wider), .alreadyThatShape)
        let square = try plan(2000, 200, .square)
        XCTAssertEqual(square.workCanvas, CGSize(width: 1024, height: 1024))
        // Zoom out's first pass would be about 960 × 96: under a model size at every side.
        for side in [1024, 1536, 2048] {
            XCTAssertEqual(reason(2000, 200, .zoomOut, side: side), .canvasTooThin, "\(side)")
        }
        XCTAssertEqual(reason(2000, 200, .zoomOut, side: 768), .imageTooThin, "the source would be under 64 px first")
    }

    /// A layout is offered only when every canvas the model gets reaches 256 px on its short side at the side.
    func testZoomOutOnALongImageNeedsRoomForAModelSize() throws {
        XCTAssertEqual(reason(2000, 600, .zoomOut, side: 1024), .canvasTooThin, "pass 1 would be 960 × 192")
        XCTAssertEqual(reason(1500, 500, .zoomOut, side: 768), .canvasTooThin)
        let first = try XCTUnwrap(try plan(1500, 500, .zoomOut, side: 1536).passes.first)
        XCTAssertGreaterThanOrEqual(first.canvas.height, 256)
        XCTAssertEqual(reason(400, 1500, .zoomOut, side: 768), .canvasTooThin, "a tall one: 204 px wide")
        XCTAssertNil(reason(1000, 500, .zoomOut, side: 1024), "2:1 fits at 1024")
    }

    func testATinyImageIsScaledUpToAModelSize() throws {
        for layout in [ExtendLayout.wider, .taller, .zoomOut] {
            let geometry = try plan(64, 64, layout)
            XCTAssertGreaterThanOrEqual(min(geometry.workCanvas.width, geometry.workCanvas.height), 256, "\(layout)")
            XCTAssertGreaterThan(geometry.scale, 1)
            XCTAssertEqual(geometry.originalRect.size, CGSize(width: 64, height: 64), "the original keeps its size")
        }
        XCTAssertEqual(reason(64, 64, .square), .alreadyThatShape)
        for layout in ExtendLayout.allCases {
            XCTAssertEqual(reason(63, 200, layout), .imageTooSmall)
            XCTAssertEqual(reason(1, 1, layout), .imageTooSmall)
        }
    }

    func testAHugePhotoZoomedOutIsCappedSoItCanBeOpenedAgain() throws {
        // A saved PNG must open again: at 4 bytes a pixel (no compression at all) it stays under the loader's limits.
        XCTAssertEqual(ExtendGeometry.maxOutputPixels, 64_000_000)
        XCTAssertLessThan(Int64(ExtendGeometry.maxOutputPixels) * 4, ImageLoader.defaultMaxBytes)
        XCTAssertLessThanOrEqual(ExtendGeometry.maxOutputPixels, ImageLoader.defaultMaxPixels)
        let geometry = try plan(11_520, 8_640, .zoomOut)
        XCTAssertLessThan(geometry.outputScale, 1)
        XCTAssertGreaterThan(geometry.finalSize.width * geometry.finalSize.height, 63_000_000)
        XCTAssertLessThanOrEqual(geometry.finalSize.width * geometry.finalSize.height, 64_000_000)
        XCTAssertEqual(try plan(6_000, 4_000, .wider).outputScale, 1, "24 MP made wider is 42.7 MP: no cap")
        XCTAssertEqual(geometry.originalRect.width, 11_520 * geometry.outputScale, accuracy: 1)
        XCTAssertEqual(geometry.originalRect.height, 8_640 * geometry.outputScale, accuracy: 1)
        XCTAssertEqual(try plan(1024, 1024, .zoomOut).outputScale, 1)
    }

    func testOddSizesWorkOnEveryLayoutAndSide() throws {
        for size in [CGSize(width: 1001, height: 777), CGSize(width: 777, height: 1001), CGSize(width: 333, height: 97),
                     CGSize(width: 4031, height: 3023), CGSize(width: 65, height: 641)] {
            for side in [512, 768, 1024, 1536] {
                for layout in ExtendLayout.allCases {
                    let result = ExtendGeometry.plan(source: size, layout: layout, side: side)
                    if case let .success(geometry) = result {
                        assertInvariants(geometry, layout: layout, side: side, file: #filePath, line: #line)
                        if geometry.scale > 1 { // scaled up only to bring the smallest model canvas to a model size
                            let smallest = geometry.passes.map { min($0.canvas.width, $0.canvas.height) }.min() ?? 0
                            XCTAssertLessThanOrEqual(smallest, 256 + 64, "\(size) \(layout) \(side)")
                        }
                    }
                }
            }
        }
        let odd = try plan(1001, 777, .wider)
        XCTAssertEqual(odd.originalRect.size, CGSize(width: 1001, height: 777))
        XCTAssertEqual(odd.finalSize.height, 777)
    }

    /// A sweep of sizes: every plan holds the invariants, and a usable layout is refused only for a reason.
    func testASweepOfSizesHoldsTheInvariants() {
        var planned = 0
        for width in stride(from: 64, through: 6000, by: 97) {
            for height in stride(from: 64, through: 6000, by: 89) {
                let size = CGSize(width: width, height: height)
                for side in [768, 1024, 1536] {
                    for layout in ExtendLayout.allCases {
                        guard case let .success(geometry) = ExtendGeometry.plan(source: size, layout: layout, side: side) else {
                            continue
                        }
                        planned += 1
                        assertInvariants(geometry, layout: layout, side: side, file: #filePath, line: #line)
                        if geometry.outputScale == 1 {
                            XCTAssertEqual(geometry.originalRect.size, size, "\(size) \(layout) \(side): no cap")
                        } else { // capped only when the full-scale result would be over the cap
                            let full = geometry.finalSize.width * geometry.finalSize.height
                                / (geometry.outputScale * geometry.outputScale)
                            XCTAssertGreaterThan(full, CGFloat(ExtendGeometry.maxOutputPixels) * 0.99, "\(size) \(layout)")
                        }
                    }
                }
                // Zoom out's first pass is 1.5 × as long as the source: up to 2.5:1, it is a model size at 1024.
                if max(width, height) * 2 <= 5 * min(width, height) {
                    XCTAssertNil(ExtendGeometry.availability(source: size, side: 1024)[.zoomOut] ?? nil, "\(size)")
                }
            }
        }
        XCTAssertGreaterThan(planned, 10_000)
    }

    func testTheWorkSizeFollowsTheSide() throws {
        XCTAssertEqual(try plan(1024, 1024, .wider, side: 768).workCanvas, CGSize(width: 736, height: 416))
        XCTAssertEqual(try plan(4000, 3000, .zoomOut, side: 1536).workCanvas.width, 1536)
        // Never above the original's scale when the image is already small enough.
        let small = try plan(500, 400, .wider)
        XCTAssertLessThanOrEqual(small.scale, 1)
    }

    func testAvailabilityListsEveryLayout() {
        let square = ExtendGeometry.availability(source: CGSize(width: 1024, height: 1024), side: 1024)
        XCTAssertEqual(Set(square.keys), Set(ExtendLayout.allCases))
        XCTAssertEqual(square[.square], .some(.alreadyThatShape))
        XCTAssertEqual(square[.wider], .some(nil))
        XCTAssertEqual(square[.zoomOut], .some(nil))
        let panorama = ExtendGeometry.availability(source: CGSize(width: 2000, height: 200), side: 1024)
        XCTAssertEqual(panorama[.taller], .some(.imageTooThin))
        XCTAssertEqual(panorama[.square], .some(nil))
        XCTAssertEqual(panorama[.zoomOut], .some(.canvasTooThin))
    }

    /// Zoom out's first pass is as tall as the source: its short side reaches the model size when the side allows.
    func testZoomOutsFirstPassReachesTheModelSize() throws {
        for (width, height) in [(64.0, 64.0), (300.0, 200.0), (200.0, 300.0), (120.0, 90.0)] {
            let geometry = try plan(width, height, .zoomOut, side: 1024)
            let first = try XCTUnwrap(geometry.passes.first)
            XCTAssertGreaterThanOrEqual(min(first.canvas.width, first.canvas.height), 256, "\(width)x\(height)")
            if height < 256 { // the first pass is as tall as the source: it is scaled up, never down
                XCTAssertGreaterThan(geometry.scale, 1, "\(width)x\(height)")
            }
        }
    }
}
