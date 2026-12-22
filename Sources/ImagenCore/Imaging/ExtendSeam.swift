import CoreGraphics

/// Matches the tone of Extend's new strips to the photo along each seam. The model's strips came out 8–12 levels off
/// the photo right at the seam, which read as a line however the two were blended (2026-12-22 check). Along each
/// growing side the difference between the photo's edge and the strip's edge is measured, smoothed along the seam, and
/// added to the strip in full at the seam (and across the ramp inside it), fading to nothing at the strip's far edge
/// and past the ends of the seam. Where two sides reach the same pixel (Zoom out's corners) their corrections are
/// averaged. A difference too large to be tone (`maxTone`) is content and is left out.
enum ExtendSeam {
    /// The largest difference, in 8-bit levels, that counts as tone. Larger than `ColourMatch.maxDrift`: the model's
    /// strips came out up to 30 levels off a plain sky (2026-12-22 check), while a content edge across the seam (the
    /// mountain's) was 75.
    static let maxTone: Float = 48

    /// How deep, in output pixels, each side of a seam is sampled.
    static let depth = 8

    /// Corrects `output` (8-bit RGBA, the scaled-up model canvas, `frame`'s size) before the photo (`kept`, RGBA of
    /// `frame.rect`'s size) is pasted, on each side in `edges`.
    static func matchTone(_ output: inout [UInt8], kept: [UInt8], frame: Frame, edges: Set<ExtendEdge>) {
        let width = frame.width, height = frame.height
        guard frame.isValid, kept.count == frame.keptWidth * frame.keptHeight * 4,
              output.count == width * height * 4 else { return }
        // Measured on the uncorrected canvas, then applied in one pass, so corners don't measure each other's corrections.
        let drifts = edges.compactMap { edge in
            drift(edge, output: output, kept: kept, frame: frame).map { SideDrift(edge: edge, values: $0) }
        }
        guard !drifts.isEmpty else { return }
        for row in 0..<height {
            for col in 0..<width {
                // Plain values, not an array: this runs for every pixel of up to 64 MP.
                var total: Float = 0, red: Float = 0, green: Float = 0, blue: Float = 0
                for side in drifts {
                    guard let reach = frame.share(side.edge, col: col, row: row) else { continue }
                    let base = reach.along * 3
                    total += reach.share
                    red += side.values[base] * reach.share
                    green += side.values[base + 1] * reach.share
                    blue += side.values[base + 2] * reach.share
                }
                guard total > 0 else { continue }
                let index = (row * width + col) * 4, scale = 1 / max(1, total)
                output[index] = shifted(output[index], by: red * scale)
                output[index + 1] = shifted(output[index + 1], by: green * scale)
                output[index + 2] = shifted(output[index + 2], by: blue * scale)
            }
        }
    }

    private static func shifted(_ value: UInt8, by amount: Float) -> UInt8 {
        UInt8(min(max((Float(value) + amount).rounded(), 0), 255))
    }

    /// One side's measured drift, per position along its seam.
    private struct SideDrift {
        let edge: ExtendEdge
        let values: [Float]
    }

    /// The canvas, where the photo sits in it (whole pixels), and the paste's ramp in pixels.
    struct Frame {
        let width: Int
        let height: Int
        let rect: CGRect
        let ramp: Int

        init(width: Int, height: Int, rect: CGRect, ramp: Int) {
            self.width = width
            self.height = height
            self.rect = rect.integral
            self.ramp = max(1, ramp)
        }

        var keptWidth: Int { Int(rect.width) }
        var keptHeight: Int { Int(rect.height) }
        var isValid: Bool {
            keptWidth > 0 && keptHeight > 0 && CGRect(x: 0, y: 0, width: width, height: height).contains(rect)
        }

        /// The photo's length along a side's seam.
        func length(_ edge: ExtendEdge) -> Int { edge.isVertical ? keptHeight : keptWidth }
        /// How much of a side's correction a pixel takes, and where along the seam it reads it; nil for none. Full from
        /// the ramp inside the seam out to the seam, fading across the strip and past the seam's ends.
        func share(_ edge: ExtendEdge, col: Int, row: Int) -> (share: Float, along: Int)? {
            let outward: Int, position: Int, start: Int
            switch edge {
            case .left: (outward, position, start) = (Int(rect.minX) - 1 - col, row, Int(rect.minY))
            case .right: (outward, position, start) = (col - Int(rect.maxX), row, Int(rect.minY))
            case .top: (outward, position, start) = (Int(rect.minY) - 1 - row, col, Int(rect.minX))
            case .bottom: (outward, position, start) = (row - Int(rect.maxY), col, Int(rect.minX))
            }
            let reach = self.reach(edge), length = self.length(edge)
            let inward = min(ramp, (edge.isVertical ? keptWidth : keptHeight) / 2)
            guard outward >= -inward, outward < reach else { return nil }
            var share: Float = outward < 0 ? 1 : 1 - Float(outward) / Float(reach)
            let along = position - start
            if along < 0 || along >= length {
                // Past the seam's end: fade over the strip on that end (Zoom out's corners).
                let past = along < 0 ? -along : along - length + 1
                let end: ExtendEdge = edge.isVertical ? (along < 0 ? .top : .bottom) : (along < 0 ? .left : .right)
                share *= max(0, 1 - Float(past) / Float(max(1, self.reach(end))))
            }
            return share > 0 ? (share, min(max(along, 0), length - 1)) : nil
        }

        /// How far the strip reaches out from the seam on a side.
        func reach(_ edge: ExtendEdge) -> Int {
            switch edge {
            case .left: return Int(rect.minX)
            case .right: return width - Int(rect.maxX)
            case .top: return Int(rect.minY)
            case .bottom: return height - Int(rect.maxY)
            }
        }
    }

    /// Per position along the seam, the photo's edge minus the strip's edge (three channels), smoothed; nil when the
    /// side has no strip or nothing along it is tone.
    private static func drift(_ edge: ExtendEdge, output: [UInt8], kept: [UInt8], frame: Frame) -> [Float]? {
        let depth = min(Self.depth, frame.reach(edge), frame.length(edge.isVertical ? .top : .left) / 2)
        guard depth > 0 else { return nil }
        let length = frame.length(edge)
        var values = [Float](repeating: 0, count: length * 3)
        var weight = [Float](repeating: 0, count: length)
        for along in 0..<length {
            var inner: [Float] = [0, 0, 0], outer: [Float] = [0, 0, 0]
            for step in 0..<depth {
                let photo = keptIndex(edge, along: along, inward: step, frame: frame)
                let strip = outputIndex(edge, along: along, outward: step, frame: frame)
                for channel in 0..<3 {
                    inner[channel] += Float(kept[photo + channel])
                    outer[channel] += Float(output[strip + channel])
                }
            }
            let difference = (0..<3).map { (inner[$0] - outer[$0]) / Float(depth) }
            guard difference.allSatisfy({ abs($0) <= maxTone }) else { continue }
            weight[along] = 1
            for channel in 0..<3 { values[along * 3 + channel] = difference[channel] }
        }
        return smoothed(values, weight: weight, radius: max(4, length / 40))
    }

    /// A weighted moving average along the seam; nil when nothing was weighted.
    private static func smoothed(_ values: [Float], weight: [Float], radius: Int) -> [Float]? {
        guard weight.contains(where: { $0 > 0 }) else { return nil }
        let length = weight.count
        var result = [Float](repeating: 0, count: length * 3)
        for index in 0..<length {
            var sum: [Float] = [0, 0, 0], total: Float = 0
            for other in max(0, index - radius)...min(length - 1, index + radius) where weight[other] > 0 {
                total += weight[other]
                for channel in 0..<3 { sum[channel] += values[other * 3 + channel] * weight[other] }
            }
            if total > 0 { for channel in 0..<3 { result[index * 3 + channel] = sum[channel] / total } }
        }
        return result
    }

    /// The photo's pixel `inward` steps in from `edge` at `along`.
    private static func keptIndex(_ edge: ExtendEdge, along: Int, inward: Int, frame: Frame) -> Int {
        let (col, row): (Int, Int)
        switch edge {
        case .left: (col, row) = (inward, along)
        case .right: (col, row) = (frame.keptWidth - 1 - inward, along)
        case .top: (col, row) = (along, inward)
        case .bottom: (col, row) = (along, frame.keptHeight - 1 - inward)
        }
        return (row * frame.keptWidth + col) * 4
    }

    /// The strip's pixel `outward` steps out from `edge` at `along` (along the photo's side).
    private static func outputIndex(_ edge: ExtendEdge, along: Int, outward: Int, frame: Frame) -> Int {
        let start = edge.isVertical ? Int(frame.rect.minY) : Int(frame.rect.minX)
        return canvasIndex(edge, position: start + along, outward: outward, frame: frame)
    }

    /// The canvas pixel at `position` along the side's axis (a row for left/right, a column for top/bottom), `outward`
    /// steps out from the seam (negative: into the photo).
    private static func canvasIndex(_ edge: ExtendEdge, position: Int, outward: Int, frame: Frame) -> Int {
        let rect = frame.rect
        let (col, row): (Int, Int)
        switch edge {
        case .left: (col, row) = (Int(rect.minX) - 1 - outward, position)
        case .right: (col, row) = (Int(rect.maxX) + outward, position)
        case .top: (col, row) = (position, Int(rect.minY) - 1 - outward)
        case .bottom: (col, row) = (position, Int(rect.maxY) + outward)
        }
        return (row * frame.width + col) * 4
    }
}

extension ExtendEdge {
    /// Left and right seams run up and down.
    var isVertical: Bool { self == .left || self == .right }
}
