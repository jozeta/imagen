import CoreGraphics
import Foundation

/// Extend's model inputs and its paste-back, on the CPU (Extend spike: the outpainting chain's recipe, built here so
/// the geometry is free of the package's placement limits).
///
/// - The canvas: mid-grey Gaussian noise (mean 128, σ 32, the same grey on every channel, seeded) with the source
///   scaled into the pass's source rect, so the strips carry no picture the model could copy.
/// - The mask: 255 in the strips, 0 in the kept source, and on each side that grows a linear ramp of `ramp` px (at most
///   half the keep's side) inside the keep, so the new picture blends into the old.
/// - The finish: the model's canvas scaled to the final size, and the original pasted back over it with the same ramp
///   at the final scale; everything inside the ramp is the original's bytes.
public enum ExtendCanvas {
    /// The pass's canvas with `source` scaled into `pass.sourceRect`; nil if a bitmap can't be drawn.
    public static func canvas(for pass: ExtendPass, source: CGImage, seed: UInt64) -> CGImage? {
        let width = Int(pass.canvas.width), height = Int(pass.canvas.height)
        let rect = pass.sourceRect.integral
        let rectWidth = Int(rect.width), rectHeight = Int(rect.height)
        guard width > 0, height > 0, rectWidth > 0, rectHeight > 0,
              CGRect(x: 0, y: 0, width: width, height: height).contains(rect),
              let scaled = Compositor.rgbaBuffer(of: source, width: rectWidth, height: rectHeight) else { return nil }
        var pixels = noise(width: width, height: height, seed: seed)
        let originX = Int(rect.minX), originY = Int(rect.minY)
        pixels.withUnsafeMutableBytes { out in
            scaled.withUnsafeBytes { src in
                for row in 0..<rectHeight {
                    let target = out.baseAddress! + ((originY + row) * width + originX) * 4
                    target.copyMemory(from: src.baseAddress! + row * rectWidth * 4, byteCount: rectWidth * 4)
                }
            }
        }
        return Compositor.image(from: pixels, width: width, height: height)
    }

    /// The pass's 8-bit grey mask (white = draw new picture); nil if a bitmap can't be drawn.
    public static func mask(for pass: ExtendPass, ramp: Int) -> CGImage? {
        let width = Int(pass.canvas.width), height = Int(pass.canvas.height)
        let rect = pass.sourceRect.integral
        guard width > 0, height > 0, CGRect(x: 0, y: 0, width: width, height: height).contains(rect) else { return nil }
        let keepWidth = Int(rect.width), keepHeight = Int(rect.height)
        // Weights of the kept source (0 = new picture, 255 = kept), per column and per row of the keep.
        let columns = keepWeights(length: keepWidth, band: band(ramp, keep: keepWidth),
                                  low: pass.growing.contains(.left), high: pass.growing.contains(.right))
        let rows = keepWeights(length: keepHeight, band: band(ramp, keep: keepHeight),
                               low: pass.growing.contains(.top), high: pass.growing.contains(.bottom))
        var pixels = [UInt8](repeating: 255, count: width * height)
        let originX = Int(rect.minX), originY = Int(rect.minY)
        for row in 0..<keepHeight {
            let base = (originY + row) * width + originX
            for col in 0..<keepWidth { pixels[base + col] = 255 - min(columns[col], rows[row]) }
        }
        return pixels.withUnsafeMutableBytes {
            Mask.greyContext(width: width, height: height, data: $0.baseAddress)?.makeImage()
        }
    }

    /// The saved image: `generated` (the last pass's canvas, `geometry.workCanvas` in size) scaled to the final size,
    /// with `original` (scaled only when the output is capped) blended in at `geometry.originalRect` over a ramp of
    /// `geometry.ramp` work px on each side that grew. Throws `CompositeError.failed` when the model's canvas isn't the
    /// work canvas's size or a bitmap can't be drawn.
    public static func finish(original: CGImage, generated: CGImage, geometry: ExtendGeometry) throws -> CGImage {
        let width = Int(geometry.finalSize.width), height = Int(geometry.finalSize.height)
        let rect = geometry.originalRect.integral
        let rectWidth = Int(rect.width), rectHeight = Int(rect.height)
        guard generated.width == Int(geometry.workCanvas.width), generated.height == Int(geometry.workCanvas.height),
              width > 0, height > 0, rectWidth > 0, rectHeight > 0,
              CGRect(x: 0, y: 0, width: width, height: height).contains(rect),
              var output = Compositor.rgbaBuffer(of: generated, width: width, height: height),
              let kept = Compositor.rgbaBuffer(of: original, width: rectWidth, height: rectHeight) else {
            throw CompositeError.failed
        }
        let growing = geometry.passes.reduce(into: Set<ExtendEdge>()) { $0.formUnion($1.growing) }

        let finalRamp = max(1, Int((Double(geometry.ramp) * geometry.outputScale / geometry.scale).rounded()))
        ExtendSeam.matchTone(&output, kept: kept, frame: .init(width: width, height: height, rect: rect, ramp: finalRamp),
                             edges: growing)
        let columns = keepWeights(length: rectWidth, band: band(finalRamp, keep: rectWidth),
                                  low: growing.contains(.left), high: growing.contains(.right))
        let rows = keepWeights(length: rectHeight, band: band(finalRamp, keep: rectHeight),
                               low: growing.contains(.top), high: growing.contains(.bottom))
        let originX = Int(rect.minX), originY = Int(rect.minY)
        output.withUnsafeMutableBytes { out in
            kept.withUnsafeBytes { src in
                for row in 0..<rectHeight {
                    let outBase = ((originY + row) * width + originX) * 4, srcBase = row * rectWidth * 4
                    for col in 0..<rectWidth {
                        let weight = Int(min(columns[col], rows[row]))
                        let outIndex = outBase + col * 4, srcIndex = srcBase + col * 4
                        if weight == 255 {
                            for channel in 0..<4 { out[outIndex + channel] = src[srcIndex + channel] }
                            continue
                        }
                        for channel in 0..<4 {
                            let new = Int(out[outIndex + channel]), old = Int(src[srcIndex + channel])
                            out[outIndex + channel] = UInt8((new * (255 - weight) + old * weight + 127) / 255)
                        }
                    }
                }
            }
        }
        guard let image = Compositor.image(from: output, width: width, height: height) else { throw CompositeError.failed }
        return image
    }

    // MARK: - Helpers

    /// The ramp's width on an axis: at most half the keep's side, at least 1.
    private static func band(_ ramp: Int, keep: Int) -> Int {
        max(1, min(ramp, keep / 2))
    }

    /// The kept source's weight (0…255) along one axis: 255 except within `band` px of a growing end, where it rises
    /// from the end (the package's smart-mask ramp, mirrored: 255 − (255 · (band − d) + band / 2) / band).
    private static func keepWeights(length: Int, band: Int, low: Bool, high: Bool) -> [UInt8] {
        var weights = [UInt8](repeating: 255, count: length)
        for distance in 0..<min(band, length) {
            let weight = UInt8(255 - (255 * (band - distance) + band / 2) / band)
            if low { weights[distance] = min(weights[distance], weight) }
            if high { weights[length - 1 - distance] = min(weights[length - 1 - distance], weight) }
        }
        return weights
    }

    /// Opaque grey Gaussian noise, mean 128, σ 32, from SplitMix64 and Box–Muller (as the package's outpainting chain).
    private static func noise(width: Int, height: Int, seed: UInt64) -> [UInt8] {
        var state = seed &+ 0x9E37_79B9_7F4A_7C15
        func next() -> UInt64 {
            state = state &+ 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
        func unit() -> Double { (Double(next() >> 11) + 1) / Double(UInt64(1) << 53) }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let gauss = (-2 * log(unit())).squareRoot() * cos(2 * .pi * unit())
            let value = UInt8(max(0, min(255, Int((128 + gauss * 32).rounded()))))
            pixels[index] = value
            pixels[index + 1] = value
            pixels[index + 2] = value
        }
        return pixels
    }
}
