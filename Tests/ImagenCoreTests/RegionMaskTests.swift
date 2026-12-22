import CoreGraphics
import XCTest
@testable import ImagenCore

/// SAM's 256² logits → an image mask: bilinear in the stretched frame, in above 0, specks and holes cleaned on the grid,
/// paint regions dilated by a square max filter, only inside the region's box.
final class RegionMaskTests: XCTestCase {
    static let side = 256
    static let cells = 256 * 256

    /// A grid of `outside` with `inside` on the cells `isIn` picks (column, row).
    static func grid(outside: Float = -1, inside: Float = 1, _ isIn: (Int, Int) -> Bool) -> [Float] {
        (0..<cells).map { isIn($0 % side, $0 / side) ? inside : outside }
    }

    static func region(_ logits: [[Float]], scores: [Float]? = nil, size: CGSize = CGSize(width: 1024, height: 1024),
                       point: CGPoint? = nil) -> RegionMask? {
        RegionMask(point: point ?? CGPoint(x: size.width / 2, y: size.height / 2), imageSize: size, logits: logits,
                   scores: scores ?? logits.indices.map { _ in 0.9 })
    }

    /// The obvious way: every pixel's bilinear sample, thresholded, then a naive square max filter.
    static func reference(_ logits: [Float], width: Int, height: Int, dilation: Int) -> [UInt8] {
        var raw = [UInt8](repeating: 0, count: width * height)
        for row in 0..<height {
            for column in 0..<width {
                let across = min(max((Double(column) + 0.5) * 256 / Double(width) - 0.5, 0), 255)
                let down = min(max((Double(row) + 0.5) * 256 / Double(height) - 0.5, 0), 255)
                let left = Int(across.rounded(.down)), upper = Int(down.rounded(.down))
                let right = min(left + 1, 255), lower = min(upper + 1, 255)
                let towardRight = Float(across - Double(left)), towardLower = Float(down - Double(upper))
                let top = logits[upper * 256 + left] * (1 - towardRight) + logits[upper * 256 + right] * towardRight
                let bottom = logits[lower * 256 + left] * (1 - towardRight) + logits[lower * 256 + right] * towardRight
                raw[row * width + column] = top * (1 - towardLower) + bottom * towardLower > 0 ? 255 : 0
            }
        }
        guard dilation > 0 else { return raw }
        // A square max filter: every pixel within `dilation` of an in-pixel (both ways) is in; the image clips it.
        var out = raw
        for index in raw.indices where raw[index] == 255 {
            let column = index % width, row = index / width
            for near in max(row - dilation, 0)...min(row + dilation, height - 1) {
                for beside in max(column - dilation, 0)...min(column + dilation, width - 1) { out[near * width + beside] = 255 }
            }
        }
        return out
    }

    func testDilationGrowsWithTheLongSide() {
        XCTAssertEqual(RegionMask.dilation(forLongSide: 512), 3)
        XCTAssertEqual(RegionMask.dilation(forLongSide: 1024), 4)
        XCTAssertEqual(RegionMask.dilation(forLongSide: 2048), 8)
        XCTAssertEqual(RegionMask.dilation(forLongSide: 3000), 12)
        XCTAssertEqual(RegionMask.dilation(forLongSide: 6000), 12)
        XCTAssertEqual(RegionMask.minimumComponentCells, 12)
        XCTAssertEqual(RegionMask.previewLongSide, 1024)
    }

    func testOneColumnLightsTheStretchedColumnsOnly() throws {
        let logits = Self.grid { column, _ in column == 128 }
        let region = try XCTUnwrap(Self.region([logits], size: CGSize(width: 3000, height: 1000)))
        let mask = region.rasterize(width: 3000, height: 1000, dilation: 0)
        let lit = Set((0..<3000).filter { mask[500 * 3000 + $0] == 255 })
        XCTAssertEqual(lit, Set(1500...1511), "u = (x + ½)·256/3000 − ½ inside (127.5, 128.5)")
        for row in [0, 999] { XCTAssertEqual(mask[row * 3000 + 1505], 255, "the whole height: the stretch, not a letterbox") }
    }

    func testTheThresholdIsAboveZero() throws {
        XCTAssertNil(Self.region([Self.grid(outside: 0, inside: 0) { _, _ in true }]), "exactly 0 is out")
        let barely = try XCTUnwrap(Self.region([Self.grid(outside: 0.001, inside: 0.001) { _, _ in true }]))
        XCTAssertTrue(barely.rasterize(width: 64, height: 64, dilation: 0).allSatisfy { $0 == 255 })
    }

    func testBilinearCrossesAtTheMidpoint() throws {
        // Columns ≤ 127 at −1, ≥ 128 at +1: on a 256-wide image pixel x samples u = x, so the crossing is between
        // columns 127 and 128; on a 512-wide image u = (x + ½)/2 − ½ is 127.5 at x = 255.5, so pixel 256 is the first in.
        let logits = Self.grid { column, _ in column >= 128 }
        let region = try XCTUnwrap(Self.region([logits], size: CGSize(width: 512, height: 512)))
        let mask = region.rasterize(width: 512, height: 512, dilation: 0)
        XCTAssertEqual(mask[100 * 512 + 255], 0)
        XCTAssertEqual(mask[100 * 512 + 256], 255)
        let narrow = region.rasterize(width: 256, height: 256, dilation: 0)
        XCTAssertEqual(narrow[10 * 256 + 127], 0)
        XCTAssertEqual(narrow[10 * 256 + 128], 255)
    }

    func testASpeckAwayFromTheClickIsRemovedAndKeptUnderIt() {
        let body = { (column: Int, row: Int) in (100..<140).contains(column) && (100..<140).contains(row) }
        let speck = { (column: Int, row: Int) in row == 20 && (20..<25).contains(column) }
        let logits = Self.grid { body($0, $1) || speck($0, $1) }
        let cleaned = RegionMask.clean(logits, keeping: (120, 120))
        XCTAssertTrue((20..<25).allSatisfy { cleaned[20 * 256 + $0] <= 0 }, "the 5-cell speck is gone")
        XCTAssertEqual(cleaned.filter { $0 > 0 }.count, 40 * 40)
        let kept = RegionMask.clean(logits, keeping: (22, 20))
        XCTAssertTrue((20..<25).allSatisfy { kept[20 * 256 + $0] > 0 }, "the clicked speck stays")
        XCTAssertEqual(kept.filter { $0 > 0 }.count, 40 * 40 + 5, "the body is 1,600 cells: kept anyway")
    }

    func testASmallHoleIsFilledAndABigOneKept() {
        let body = { (column: Int, row: Int) in (100..<160).contains(column) && (100..<160).contains(row) }
        let small = { (column: Int, row: Int) in (110..<112).contains(column) && (110..<112).contains(row) }
        let big = { (column: Int, row: Int) in (130..<140).contains(column) && (130..<140).contains(row) }
        let cleaned = RegionMask.clean(Self.grid { body($0, $1) && !small($0, $1) && !big($0, $1) }, keeping: (105, 105))
        XCTAssertTrue(cleaned[110 * 256 + 110] > 0, "the 4-cell hole is filled")
        XCTAssertTrue(cleaned[135 * 256 + 135] <= 0, "the 100-cell hole stays")
        XCTAssertTrue(cleaned[5 * 256 + 5] <= 0, "the outside touches the border: never a hole")
    }

    func testADotGrowsToASquareByTheDilation() {
        var buffer = [UInt8](repeating: 0, count: 1024 * 1024)
        buffer[500 * 1024 + 600] = 255
        RegionMask.dilate(&buffer, width: 1024, height: 1024,
                          region: CGRect(x: 0, y: 0, width: 1024, height: 1024), radius: 4)
        XCTAssertEqual(buffer.filter { $0 == 255 }.count, 81)
        for row in 496...504 { for column in 596...604 { XCTAssertEqual(buffer[row * 1024 + column], 255) } }
        XCTAssertEqual(buffer[495 * 1024 + 600], 0)
        XCTAssertEqual(buffer[500 * 1024 + 605], 0)
    }

    func testRasterizeEqualsAFullFrameRaster() throws {
        var generator = SystemRandomNumberGenerator()
        // Random blobs: a coarse random field, smoothed by bilinear, crosses 0 in many places (edges included).
        let coarse = (0..<(17 * 17)).map { _ in Float.random(in: -1...1, using: &generator) }
        let logits = (0..<Self.cells).map { cell -> Float in
            let column = cell % 256, row = cell / 256
            return coarse[(row / 16) * 17 + column / 16] + (row < 3 && column < 3 ? 2 : 0)
        }
        for (width, height, dilation) in [(300, 200, 0), (300, 200, 3), (97, 251, 5), (256, 256, 4)] {
            let size = CGSize(width: width, height: height)
            let region = try XCTUnwrap(Self.region([logits], size: size, point: .zero))
            let chosen = region.candidates[region.chosen].logits
            XCTAssertEqual(region.rasterize(width: width, height: height, dilation: dilation),
                           Self.reference(chosen, width: width, height: height, dilation: dilation),
                           "\(width) × \(height), d = \(dilation)")
        }
    }

    func testABoxLimitedRasterOfASmallObjectEqualsTheFullOne() throws {
        let logits = Self.grid { column, row in (200..<210).contains(column) && (30..<45).contains(row) }
        let size = CGSize(width: 1200, height: 900)
        let region = try XCTUnwrap(Self.region([logits], size: size, point: CGPoint(x: 960, y: 126)))
        let bounds = try XCTUnwrap(region.pixelBounds(dilation: 12))
        XCTAssertLessThan(bounds.width * bounds.height, 1200 * 900 / 50, "a small object costs little")
        XCTAssertEqual(region.rasterize(width: 1200, height: 900, dilation: 12),
                       Self.reference(logits, width: 1200, height: 900, dilation: 12))
    }

    func testThePreviewIsADownscaledRaster() throws {
        let logits = Self.grid { column, row in (column - 128) * (column - 128) + (row - 100) * (row - 100) < 50 * 50 }
        let region = try XCTUnwrap(Self.region([logits], size: CGSize(width: 4000, height: 3000)))
        let preview = region.preview(dilated: false)
        XCTAssertEqual(preview.width, 1024)
        XCTAssertEqual(preview.height, 768)
        let alpha = try Self.alpha(of: preview)
        let full = region.rasterize(width: 4000, height: 3000, dilation: 0)
        var differing = 0
        for row in 0..<768 {
            for column in 0..<1024 {
                let fullColumn = min(Int((Double(column) + 0.5) * 4000 / 1024), 3999)
                let fullRow = min(Int((Double(row) + 0.5) * 3000 / 768), 2999)
                guard alpha[row * 1024 + column] != full[fullRow * 4000 + fullColumn] else { continue }
                let edge = (-1...1).contains { down in (-1...1).contains { across in
                    let near = min(max(row + down, 0), 767), beside = min(max(column + across, 0), 1023)
                    return alpha[near * 1024 + beside] != alpha[row * 1024 + column]
                } }
                if !edge { differing += 1 }
            }
        }
        XCTAssertEqual(differing, 0)
        XCTAssertGreaterThan(alpha.filter { $0 == 255 }.count, 0)
        XCTAssertEqual(region.coverage, Double(alpha.filter { $0 == 255 }.count) / Double(1024 * 768), accuracy: 1e-9)
        let dilated = try Self.alpha(of: region.preview(dilated: true))
        XCTAssertGreaterThan(dilated.filter { $0 == 255 }.count, alpha.filter { $0 == 255 }.count)
        let small = try XCTUnwrap(Self.region([logits], size: CGSize(width: 300, height: 200))).preview(dilated: false)
        XCTAssertEqual([small.width, small.height], [300, 200], "never upscaled")
    }

    /// The preview's alpha bytes, and a check that it is white where it is opaque.
    static func alpha(of image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = try XCTUnwrap(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let opaque = stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0 + 3] == 255 }
        XCTAssertTrue(opaque.allSatisfy { bytes[$0] == 255 && bytes[$0 + 1] == 255 && bytes[$0 + 2] == 255 })
        return stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
    }

    func testCandidatesAreSortedByScoreAndCycle() throws {
        let small = Self.grid { column, row in (120..<136).contains(column) && (120..<136).contains(row) }
        let medium = Self.grid { column, row in (100..<156).contains(column) && (100..<156).contains(row) }
        let large = Self.grid { column, row in (60..<196).contains(column) && (60..<196).contains(row) }
        let region = try XCTUnwrap(Self.region([small, medium, large], scores: [0.4, 0.95, 0.7]))
        XCTAssertEqual(region.candidates.map(\.score), [0.95, 0.7, 0.4])
        XCTAssertEqual(region.candidates.map(\.cellCount), [56 * 56, 136 * 136, 16 * 16])
        XCTAssertEqual(region.bestScore, 0.95)
        XCTAssertEqual(region.chosen, 0)
        XCTAssertTrue(region.hasOtherOutlines)
        let next = region.nextOutline()
        XCTAssertEqual(next.chosen, 1)
        XCTAssertEqual(next.nextOutline().chosen, 2)
        XCTAssertEqual(next.nextOutline().nextOutline().chosen, 0)
        XCTAssertEqual(region.point, CGPoint(x: 512, y: 512))
        XCTAssertEqual(region.imageSize, CGSize(width: 1024, height: 1024))
    }

    func testEmptyCandidatesAreDroppedAndAllEmptyIsNil() throws {
        let empty = Self.grid { _, _ in false }
        let body = Self.grid { column, row in (100..<140).contains(column) && (100..<140).contains(row) }
        let region = try XCTUnwrap(Self.region([empty, body, empty], scores: [0.99, 0.5, 0.8]))
        XCTAssertEqual(region.candidates.count, 1)
        XCTAssertEqual(region.bestScore, 0.5)
        XCTAssertFalse(region.hasOtherOutlines)
        XCTAssertEqual(region.nextOutline().chosen, 0)
        let twins = try XCTUnwrap(Self.region([body, body], scores: [0.9, 0.8]))
        XCTAssertFalse(twins.hasOtherOutlines, "the same cells twice are one outline")
        XCTAssertNil(Self.region([empty, empty, empty]))
        let specks = Self.grid { column, row in row == 3 && (3..<6).contains(column) }
        XCTAssertNil(Self.region([specks], point: CGPoint(x: 900, y: 900)), "only a speck away from the click")
    }

    func testPixelBoundsCoverTheRegionAndItsDilation() throws {
        let logits = Self.grid { column, row in (64..<128).contains(column) && (64..<128).contains(row) }
        let region = try XCTUnwrap(Self.region([logits]))
        let tight = try XCTUnwrap(region.pixelBounds(dilation: 0))
        let mask = region.rasterize(width: 1024, height: 1024, dilation: 0)
        for index in mask.indices where mask[index] == 255 {
            XCTAssertTrue(tight.contains(CGPoint(x: index % 1024, y: index / 1024)))
        }
        let wide = try XCTUnwrap(region.pixelBounds(dilation: 8))
        XCTAssertEqual(wide, tight.insetBy(dx: -8, dy: -8))
        let edge = try XCTUnwrap(Self.region([Self.grid { column, _ in column < 3 }]))
        XCTAssertEqual(try XCTUnwrap(edge.pixelBounds(dilation: 8)).minX, 0, "clipped to the image")
    }
}
