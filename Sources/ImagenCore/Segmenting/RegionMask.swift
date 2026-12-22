import Accelerate
import CoreGraphics
import Foundation

/// One click's outline from SAM: its three candidate masks as 256² logits over the stretched image frame
/// (`SegmentGeometry`), cleaned, best score first, and the one chosen (Next outline cycles them).
///
/// To image pixels: pixel (x, y) samples the chosen logits at u = (x + ½) · 256 / W − ½, v = (y + ½) · 256 / H − ½,
/// bilinear, clamped at the edges, and is in when the sample is above 0 (SAM's own threshold). Only the region's box is
/// computed, so a small object in a large photo costs little. Paint regions are dilated by a square max filter
/// (`dilation(forLongSide:)`) so soft edges sit inside the edit's feather.
public struct RegionMask: Equatable, Sendable {
    /// One of SAM's answers: 256 × 256 logits, row-major, cleaned (`clean`).
    public struct Candidate: Equatable, Sendable {
        public let logits: [Float]
        public let score: Float
        /// Cells above 0.
        public let cellCount: Int
    }

    /// Connected specks and holes smaller than this many cells (≈ 0.02 % of the image) are cleaned away.
    public static let minimumComponentCells = 12
    /// The canvas preview's longest side.
    public static let previewLongSide = 1024

    private static let side = SegmentGeometry.logitSide
    private static let cellTotal = side * side

    /// The click, in image pixels (top-left origin).
    public let point: CGPoint
    public let imageSize: CGSize
    /// Highest score first; never empty.
    public let candidates: [Candidate]
    /// The candidate in use (0, the best, at first).
    public private(set) var chosen = 0

    /// Cleans each candidate (keeping the clicked cell's component), drops the empty ones and sorts the rest by score.
    /// Nil when nothing is left, or the image has no size. `logits` are 256 × 256 each; any other count is dropped.
    public init?(point: CGPoint, imageSize: CGSize, logits: [[Float]], scores: [Float]) {
        guard imageSize.width >= 1, imageSize.height >= 1 else { return nil }
        let cell = SegmentGeometry.logitCell(point, imageSize: imageSize)
        var kept: [(index: Int, candidate: Candidate)] = []
        for (index, (raw, score)) in zip(logits, scores).enumerated() where raw.count == Self.cellTotal {
            let cleaned = Self.clean(raw, keeping: cell)
            let count = cleaned.reduce(0) { $1 > 0 ? $0 + 1 : $0 }
            if count > 0 { kept.append((index, Candidate(logits: cleaned, score: score, cellCount: count))) }
        }
        guard !kept.isEmpty else { return nil }
        func key(_ score: Float) -> Float { score.isNaN ? -.infinity : score }
        candidates = kept.sorted {
            key($0.candidate.score) != key($1.candidate.score) ? key($0.candidate.score) > key($1.candidate.score)
                : $0.index < $1.index
        }.map(\.candidate)
        self.point = point
        self.imageSize = imageSize
    }

    /// The paint dilation in pixels for an image's longest side: clamp(round(0.004 × side), 3, 12).
    public static func dilation(forLongSide side: Int) -> Int {
        min(max(Int((0.004 * Double(side)).rounded()), 3), 12)
    }

    public var bestScore: Float { candidates[0].score }

    /// Another candidate outlines different cells, so Next outline would change something.
    public var hasOtherOutlines: Bool {
        let shapes = candidates.map { $0.logits.map { $0 > 0 } }
        return shapes.dropFirst().contains { $0 != shapes[0] }
    }

    /// The same click with the next candidate by score chosen (after the last, the first again).
    public func nextOutline() -> RegionMask {
        var next = self
        next.chosen = (chosen + 1) % candidates.count
        return next
    }

    /// The pixels the chosen outline can touch at the image's size: its cells above 0 mapped to pixels with a cell
    /// around them, grown by `dilation`, clipped to the image. Nil for no cells (never, for a made region).
    public func pixelBounds(dilation: Int) -> CGRect? {
        bounds(width: Int(imageSize.width), height: Int(imageSize.height), dilation: dilation)?.rect
    }

    /// The chosen outline as a `width` × `height` mask (0 or 255, row-major, top row first), dilated by `dilation`
    /// pixels when above 0.
    public func rasterize(width: Int, height: Int, dilation: Int) -> [UInt8] {
        guard width > 0, height > 0 else { return [] }
        var mask = [UInt8](repeating: 0, count: width * height)
        guard let core = bounds(width: width, height: height, dilation: 0) else { return mask }
        let logits = candidates[chosen].logits
        let columns = Self.samples(core.columns, length: width)
        let rows = Self.samples(core.rows, length: height)
        mask.withUnsafeMutableBufferPointer { out in
            logits.withUnsafeBufferPointer { cells in
                for (pixelRow, row) in zip(core.rows, rows) {
                    let line = pixelRow * width, top = row.low * Self.side, bottom = row.high * Self.side
                    for (pixelColumn, column) in zip(core.columns, columns) {
                        let upper = cells[top + column.low] * (1 - column.fraction) + cells[top + column.high] * column.fraction
                        let lower = cells[bottom + column.low] * (1 - column.fraction)
                            + cells[bottom + column.high] * column.fraction
                        if upper * (1 - row.fraction) + lower * row.fraction > 0 { out[line + pixelColumn] = 255 }
                    }
                }
            }
        }
        if dilation > 0, let outer = bounds(width: width, height: height, dilation: dilation) {
            Self.dilate(&mask, width: width, height: height, region: outer.rect, radius: dilation)
        }
        return mask
    }

    /// The preview's size: the image's, scaled down so its longest side is at most `previewLongSide`.
    var previewSize: (width: Int, height: Int) {
        let scale = min(1, CGFloat(Self.previewLongSide) / max(imageSize.width, imageSize.height))
        return (max(1, Int((imageSize.width * scale).rounded())), max(1, Int((imageSize.height * scale).rounded())))
    }

    /// The chosen outline for the canvas: white with the mask as alpha (premultiplied RGBA), longest side at most
    /// `previewLongSide`; `dilated` grows it by the paint dilation scaled to the preview.
    public func preview(dilated: Bool) -> CGImage {
        let (width, height) = previewSize
        let full = Self.dilation(forLongSide: Int(max(imageSize.width, imageSize.height)))
        let scaled = dilated ? Int((Double(full) * Double(width) / Double(imageSize.width)).rounded()) : 0
        let mask = rasterize(width: width, height: height, dilation: scaled)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for index in mask.indices where mask[index] == 255 {
            bytes[index * 4] = 255
            bytes[index * 4 + 1] = 255
            bytes[index * 4 + 2] = 255
            bytes[index * 4 + 3] = 255
        }
        // A fixed-size RGBA bitmap from our own bytes: making it can't fail.
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// The fraction of the image the chosen outline covers (undilated, at the preview's size).
    public var coverage: Double {
        let (width, height) = previewSize
        let mask = rasterize(width: width, height: height, dilation: 0)
        return Double(mask.reduce(0) { $1 == 255 ? $0 + 1 : $0 }) / Double(width * height)
    }

    // MARK: - Geometry

    /// Inclusive pixel ranges.
    private struct PixelBox {
        let columns: ClosedRange<Int>
        let rows: ClosedRange<Int>

        var rect: CGRect {
            CGRect(x: columns.lowerBound, y: rows.lowerBound, width: columns.count, height: rows.count)
        }
    }

    private struct Sample {
        let low: Int
        let high: Int
        let fraction: Float
    }

    /// Each pixel's two neighbouring cells along one axis and the weight of the second.
    private static func samples(_ pixels: ClosedRange<Int>, length: Int) -> [Sample] {
        pixels.map { pixel in
            let position = min(max((Double(pixel) + 0.5) * Double(side) / Double(length) - 0.5, 0), Double(side - 1))
            let low = Int(position.rounded(.down))
            return Sample(low: low, high: min(low + 1, side - 1), fraction: Float(position - Double(low)))
        }
    }

    /// Inclusive pixel bounds at a size: a pixel outside the cells above 0 and the cell around them samples only cells
    /// at or below 0, so it is out; one more pixel on each side for rounding, then `dilation`, clipped.
    private func bounds(width: Int, height: Int, dilation: Int) -> PixelBox? {
        let logits = candidates[chosen].logits
        var minColumn = Self.side, maxColumn = -1, minRow = Self.side, maxRow = -1
        for index in logits.indices where logits[index] > 0 {
            let column = index % Self.side, row = index / Self.side
            minColumn = min(minColumn, column)
            maxColumn = max(maxColumn, column)
            minRow = min(minRow, row)
            maxRow = max(maxRow, row)
        }
        guard maxColumn >= 0, width > 0, height > 0 else { return nil }
        func low(_ cell: Int, _ length: Int) -> Int {
            Int(((Double(cell) - 0.5) * Double(length) / Double(Self.side) - 0.5).rounded(.down)) - 1 - dilation
        }
        func high(_ cell: Int, _ length: Int) -> Int {
            Int(((Double(cell) + 1.5) * Double(length) / Double(Self.side) - 0.5).rounded(.up)) + 1 + dilation
        }
        return PixelBox(columns: max(low(minColumn, width), 0)...min(high(maxColumn, width), width - 1),
                        rows: max(low(minRow, height), 0)...min(high(maxRow, height), height - 1))
    }

    /// A square max filter of side 2 · `radius` + 1 over `region` of a row-major 8-bit mask (vImage; only pixels inside
    /// the region count, so the region must reach `radius` past every pixel that is in, or the image's edge).
    static func dilate(_ mask: inout [UInt8], width: Int, height: Int, region: CGRect, radius: Int) {
        let left = max(Int(region.minX), 0), top = max(Int(region.minY), 0)
        let regionWidth = min(Int(region.maxX), width) - left, regionHeight = min(Int(region.maxY), height) - top
        guard radius > 0, regionWidth > 0, regionHeight > 0 else { return }
        let kernel = vImagePixelCount(2 * radius + 1)
        var result = [UInt8](repeating: 0, count: regionWidth * regionHeight)
        mask.withUnsafeMutableBufferPointer { pixels in
            result.withUnsafeMutableBufferPointer { out in
                var source = vImage_Buffer(data: pixels.baseAddress! + top * width + left,
                                           height: vImagePixelCount(regionHeight), width: vImagePixelCount(regionWidth),
                                           rowBytes: width)
                var destination = vImage_Buffer(data: out.baseAddress!, height: vImagePixelCount(regionHeight),
                                                width: vImagePixelCount(regionWidth), rowBytes: regionWidth)
                _ = vImageMax_Planar8(&source, &destination, nil, 0, 0, kernel, kernel, vImage_Flags(kvImageNoFlags))
                for row in 0..<regionHeight {
                    (pixels.baseAddress! + (top + row) * width + left)
                        .update(from: out.baseAddress! + row * regionWidth, count: regionWidth)
                }
            }
        }
    }

    // MARK: - Cleaning

    /// Drops 4-connected components of cells above 0 under `minimumComponentCells` (set to −1) unless they hold
    /// `cell` (column, row), and fills holes (components of cells at or below 0 not touching the border) under the same
    /// size (set to +1). Both are judged on the logits as given. Logits of another count come back unchanged.
    static func clean(_ logits: [Float], keeping cell: (Int, Int)) -> [Float] {
        guard logits.count == cellTotal else { return logits }
        let inside = logits.map { $0 > 0 }
        let clicked = cell.1 * side + cell.0
        var cleaned = logits
        for component in components(of: inside) where component.cells.count < minimumComponentCells {
            if component.inside {
                guard !component.cells.contains(clicked) else { continue }
                for index in component.cells { cleaned[index] = -1 }
            } else if !component.touchesBorder {
                for index in component.cells { cleaned[index] = 1 }
            }
        }
        return cleaned
    }

    private struct Component {
        let inside: Bool
        var cells: [Int] = []
        var touchesBorder = false
    }

    /// The 4-connected components of equal cells (inside, or not).
    private static func components(of inside: [Bool]) -> [Component] {
        var seen = [Bool](repeating: false, count: inside.count)
        var result: [Component] = []
        var stack: [Int] = []
        for start in inside.indices where !seen[start] {
            var component = Component(inside: inside[start])
            seen[start] = true
            stack.append(start)
            while let index = stack.popLast() {
                component.cells.append(index)
                let column = index % side, row = index / side
                if column == 0 || row == 0 || column == side - 1 || row == side - 1 { component.touchesBorder = true }
                for (next, valid) in [(index - 1, column > 0), (index + 1, column < side - 1),
                                      (index - side, row > 0), (index + side, row < side - 1)]
                    where valid && !seen[next] && inside[next] == component.inside {
                    seen[next] = true
                    stack.append(next)
                }
            }
            result.append(component)
        }
        return result
    }
}
