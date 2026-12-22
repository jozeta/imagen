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

    /// Softened inside its own edge only: shrunk by `radius`, then blurred by `radius`, and never above the mask, so
    /// nothing outside it turns on and its middle stays fully on.
    static func featheredInside(_ mask: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        guard radius > 0 else { return mask }
        let soft = blurred(eroded(mask, width: width, height: height, radius: radius), width: width, height: height,
                           radius: radius)
        return zip(soft, mask).map { min($0, $1) }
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
