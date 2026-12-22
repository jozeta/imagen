import Accelerate

/// Grows, shrinks and softens a mask of one byte per pixel (255 = on), rows top to bottom. Square neighbourhoods:
/// `radius` pixels in each direction.
enum MaskShaping {
    /// Every pixel within `radius` of an on pixel takes its value (a max filter).
    static func dilated(_ mask: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        filtered(mask, width: width, height: height, radius: radius, maximum: true)
    }

    /// Only pixels whose whole `radius` neighbourhood is on stay on (a min filter).
    static func eroded(_ mask: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        filtered(mask, width: width, height: height, radius: radius, maximum: false)
    }

    /// Softened by two box blurs whose radii add up to `radius`, so it reaches `radius` pixels past the edge both ways.
    static func blurred(_ mask: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        guard radius > 0, width > 0, height > 0, mask.count == width * height else { return mask }
        let first = (radius + 1) / 2, second = radius / 2
        var result = boxBlurred(mask, width: width, height: height, reach: first)
        if second > 0 { result = boxBlurred(result, width: width, height: height, reach: second) }
        return result
    }

    /// Softened inside its own edge only: each on pixel's strength rises with its distance from the edge, reaching full
    /// at `radius` pixels in, or sooner where the mask is narrower (at the middle of a stroke thinner than 2 × radius),
    /// so nothing outside turns on and no thin stroke is lost. Beyond the image counts as inside.
    static func featheredInside(_ mask: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        guard radius > 0, width > 0, height > 0, mask.count == width * height else { return mask }
        let distance = distanceInside(mask, width: width, height: height)
        // The local half-width: the largest distance nearby, so a thin stroke's middle counts as far enough in.
        let depth = filtered(distance.map { UInt8(min($0.rounded(.up), 255)) }, width: width, height: height,
                             radius: radius, maximum: true)
        return (0..<mask.count).map { pixel in
            guard mask[pixel] > 0 else { return 0 }
            let reach = max(1, min(Float(radius), Float(depth[pixel])))
            let strength = min(1, distance[pixel] / reach)
            return UInt8(min(Float(mask[pixel]), (strength * 255).rounded()))
        }
    }

    /// For each on pixel (> 127), about how far (in pixels, chamfer 1 / 1.4) the nearest off pixel is; 0 for off pixels.
    static func distanceInside(_ mask: [UInt8], width: Int, height: Int) -> [Float] {
        let far = Float(width + height)
        var distance = mask.map { $0 > 127 ? far : 0 }
        let diagonal: Float = 1.4
        func relax(_ pixel: Int, _ col: Int, _ row: Int, _ cost: Float) {
            guard col >= 0, col < width, row >= 0, row < height else { return }
            distance[pixel] = min(distance[pixel], distance[row * width + col] + cost)
        }
        for row in 0..<height {
            for col in 0..<width where distance[row * width + col] > 0 {
                let pixel = row * width + col
                relax(pixel, col - 1, row, 1)
                relax(pixel, col, row - 1, 1)
                relax(pixel, col - 1, row - 1, diagonal)
                relax(pixel, col + 1, row - 1, diagonal)
            }
        }
        for row in stride(from: height - 1, through: 0, by: -1) {
            for col in stride(from: width - 1, through: 0, by: -1) where distance[row * width + col] > 0 {
                let pixel = row * width + col
                relax(pixel, col + 1, row, 1)
                relax(pixel, col, row + 1, 1)
                relax(pixel, col + 1, row + 1, diagonal)
                relax(pixel, col - 1, row + 1, diagonal)
            }
        }
        // A mask with no off pixel at all: everything is "far", full strength.
        return distance
    }

    private static func filtered(_ mask: [UInt8], width: Int, height: Int, radius: Int, maximum: Bool) -> [UInt8] {
        guard radius > 0, width > 0, height > 0, mask.count == width * height else { return mask }
        var source = mask
        var result = [UInt8](repeating: 0, count: mask.count)
        let kernel = vImagePixelCount(radius * 2 + 1)
        let status = source.withUnsafeMutableBytes { src in
            result.withUnsafeMutableBytes { dst -> vImage_Error in
                var from = vImage_Buffer(data: src.baseAddress, height: vImagePixelCount(height),
                                         width: vImagePixelCount(width), rowBytes: width)
                var into = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(height),
                                         width: vImagePixelCount(width), rowBytes: width)
                // Beyond the image counts as off for growing and as on for shrinking (the edge doesn't eat a mask).
                let flags = vImage_Flags(kvImageEdgeExtend)
                return maximum
                    ? vImageMax_Planar8(&from, &into, nil, 0, 0, kernel, kernel, flags)
                    : vImageMin_Planar8(&from, &into, nil, 0, 0, kernel, kernel, flags)
            }
        }
        return status == kvImageNoError ? result : mask
    }

    private static func boxBlurred(_ mask: [UInt8], width: Int, height: Int, reach: Int) -> [UInt8] {
        var source = mask
        var result = [UInt8](repeating: 0, count: mask.count)
        let kernel = UInt32(reach * 2 + 1)
        let status = source.withUnsafeMutableBytes { src in
            result.withUnsafeMutableBytes { dst -> vImage_Error in
                var from = vImage_Buffer(data: src.baseAddress, height: vImagePixelCount(height),
                                         width: vImagePixelCount(width), rowBytes: width)
                var into = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(height),
                                         width: vImagePixelCount(width), rowBytes: width)
                return vImageBoxConvolve_Planar8(&from, &into, nil, 0, 0, kernel, kernel, 0,
                                                 vImage_Flags(kvImageEdgeExtend))
            }
        }
        return status == kvImageNoError ? result : mask
    }
}
