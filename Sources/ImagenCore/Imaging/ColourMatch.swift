import Foundation

/// Takes the model's colour drift out of a patch. The model's output covers the whole crop, so around the brushed area
/// the drift is plain to see (the photo minus the patch); it is spread smoothly into the brushed area and added to the
/// whole patch. A Remove fill a few levels darker than the sky around it read as a band (2026-12-22 check).
///
/// The drift is low-frequency on purpose: a pixel that differs by more than `maxDrift` in any channel is left out (that
/// is content the model changed, not drift), and the finest `smoothLevels` levels of the pyramid are skipped, so
/// neither grain nor edges are copied.
enum ColourMatch {
    /// The largest per-pixel difference, in 8-bit levels, that counts as drift.
    static let maxDrift: Float = 24
    /// Pyramid levels skipped at the fine end: the drift is smooth over 2^3 = 8 pixels.
    static let smoothLevels = 3

    /// `patch` and `photo` are 8-bit RGBA of width × height (the photo scaled to the patch); `unknown` (one byte per
    /// pixel, 255 = unknown) is where the photo doesn't show what the patch should match: the brushed area. Returns the
    /// patch with the drift added to its colour (alpha kept), or the patch as it is when nothing is known.
    static func matched(patch: [UInt8], photo: [UInt8], unknown: [UInt8], width: Int, height: Int) -> [UInt8] {
        let count = width * height
        guard count > 0, patch.count == count * 4, photo.count == count * 4, unknown.count == count else { return patch }
        var drift = [Float](repeating: 0, count: count * 3)
        var weight = [Float](repeating: 0, count: count)
        for pixel in 0..<count {
            var isDrift = true
            for channel in 0..<3 {
                let difference = Float(photo[pixel * 4 + channel]) - Float(patch[pixel * 4 + channel])
                drift[pixel * 3 + channel] = difference
                isDrift = isDrift && abs(difference) <= maxDrift
            }
            weight[pixel] = isDrift ? 1 - Float(unknown[pixel]) / 255 : 0
        }
        guard let field = SmoothFill.filled(drift, weight: weight, width: width, height: height,
                                            skippingFinest: smoothLevels) else { return patch }
        var output = patch
        for pixel in 0..<count {
            for channel in 0..<3 {
                let value = Float(patch[pixel * 4 + channel]) + field[pixel * 3 + channel]
                output[pixel * 4 + channel] = UInt8(min(max(value.rounded(), 0), 255))
            }
        }
        return output
    }
}

/// Spreads known values (three channels) over a whole image with push-pull interpolation: weighted averages down a
/// pyramid, then back up, each level keeping its own known share and taking the rest from the coarser level.
enum SmoothFill {
    /// `values` (three per pixel) where `weight` (0 to 1 per pixel) says how much each is known. The finest
    /// `skippingFinest` levels don't use their own values, so the result is smooth over 2^that pixels. Nil when
    /// nothing is known.
    static func filled(_ values: [Float], weight: [Float], width: Int, height: Int,
                       skippingFinest skip: Int = 0) -> [Float]? {
        var levels = [Level(width: width, height: height, sums: zip(values.indices, values).map { index, value in
            value * weight[index / 3]
        }, weight: weight)]
        while let last = levels.last, last.width > 1 || last.height > 1 { levels.append(last.halved()) }
        guard let top = levels.last, top.weight[0] > 0 else { return nil }
        var fill = top.averages
        for (index, level) in levels.enumerated().dropLast().reversed() {
            fill = level.pulled(coarse: fill, usingOwn: index >= skip)
        }
        return fill
    }

    private struct Level {
        let width: Int
        let height: Int
        /// Weighted sums, three per pixel.
        let sums: [Float]
        /// How much is known per pixel (0 to 1 at the bottom, sums of up to four above it).
        let weight: [Float]

        var averages: [Float] {
            (0..<sums.count).map { weight[$0 / 3] > 0 ? sums[$0] / weight[$0 / 3] : 0 }
        }

        func halved() -> Level {
            let coarseWidth = (width + 1) / 2, coarseHeight = (height + 1) / 2
            var sums = [Float](repeating: 0, count: coarseWidth * coarseHeight * 3)
            var weight = [Float](repeating: 0, count: coarseWidth * coarseHeight)
            for row in 0..<height {
                for col in 0..<width {
                    let fine = row * width + col, coarse = (row / 2) * coarseWidth + col / 2
                    weight[coarse] += self.weight[fine]
                    for channel in 0..<3 { sums[coarse * 3 + channel] += self.sums[fine * 3 + channel] }
                }
            }
            return Level(width: coarseWidth, height: coarseHeight, sums: sums, weight: weight)
        }

        /// This level filled from the coarser one (bilinear), keeping its own known share when `usingOwn`.
        func pulled(coarse: [Float], usingOwn: Bool) -> [Float] {
            let coarseWidth = (width + 1) / 2, coarseHeight = (height + 1) / 2
            var result = [Float](repeating: 0, count: width * height * 3)
            for row in 0..<height {
                let sourceY = min(max((Float(row) + 0.5) / 2 - 0.5, 0), Float(coarseHeight - 1))
                let top = Int(sourceY), bottom = min(top + 1, coarseHeight - 1), down = sourceY - Float(top)
                for col in 0..<width {
                    let sourceX = min(max((Float(col) + 0.5) / 2 - 0.5, 0), Float(coarseWidth - 1))
                    let left = Int(sourceX), right = min(left + 1, coarseWidth - 1), across = sourceX - Float(left)
                    let pixel = row * width + col
                    let known = usingOwn ? min(weight[pixel], 1) : 0
                    for channel in 0..<3 {
                        func value(_ column: Int, _ line: Int) -> Float { coarse[(line * coarseWidth + column) * 3 + channel] }
                        let upper = value(left, top) * (1 - across) + value(right, top) * across
                        let lower = value(left, bottom) * (1 - across) + value(right, bottom) * across
                        let upsampled = upper * (1 - down) + lower * down
                        let own = known > 0 ? sums[pixel * 3 + channel] / weight[pixel] : 0
                        result[pixel * 3 + channel] = known * own + (1 - known) * upsampled
                    }
                }
            }
            return result
        }
    }
}
