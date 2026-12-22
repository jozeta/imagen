import Accelerate
import CoreGraphics

/// A fixed-shape upscaling model: planar RGB in (`3 × tileSide²` values, 0…1, channel by channel, rows top to bottom),
/// planar RGB out at `scale` times the side. The Core ML upscaler is one; tests use fakes.
public protocol TileModel {
    var tileSide: Int { get }
    var scale: Int { get }
    func upscale(_ planar: [Float]) throws -> [Float]
}

public enum UpscaleError: Error, Equatable, Sendable {
    /// The image couldn't be drawn into a pixel buffer, or the result couldn't be made.
    case badImage
    /// The model returned the wrong number of values, or can't make this factor.
    case badModelOutput
}

/// Runs an image through a `TileModel` tile by tile (`UpscaleTiling`) and blends the tiles into one image `factor`
/// times larger. The image is drawn into 8-bit sRGB RGBA; with transparency its colour is unpremultiplied (and spread
/// into fully transparent pixels, so no black seeps in at edges), and alpha is scaled on its own with vImage's
/// high-quality resampler. For ×2 each ×4 tile is halved the same way before it is blended, so the full ×4 image never
/// exists. The output buffer becomes the result's pixels without a copy (at 64 MP each copy is 256 MB). Synchronous:
/// callers run it off the main actor.
public enum TileUpscaler {
    /// Makes the result's image over its pixels (tests stand in for it).
    typealias MakeImage = (_ provider: CGDataProvider, _ width: Int, _ height: Int) -> CGImage?

    public static func run(_ image: CGImage, factor: UpscaleFactor, model: TileModel, isCancelled: () -> Bool,
                           progress: (Double) -> Void) throws -> CGImage {
        try upscale(image, factor: factor, model: model, isCancelled: isCancelled, progress: progress)
    }

    /// `run`, with the image maker replaceable and `released` told when the output buffer is freed (tests count it).
    static func upscale(_ image: CGImage, factor: UpscaleFactor, model: TileModel, isCancelled: () -> Bool,
                        progress: (Double) -> Void, makeImage: MakeImage = Self.makeImage,
                        released: (@Sendable () -> Void)? = nil) throws -> CGImage {
        let width = image.width, height = image.height
        let tile = model.tileSide, outTile = tile * factor.rawValue
        // A tile must be wider than the band its neighbours share, or the tiling never advances.
        guard tile > UpscaleTiling.defaultBand else { throw UpscaleError.badModelOutput }
        guard width > 0, height > 0, model.scale % factor.rawValue == 0,
              var source = Compositor.rgbaBuffer(of: image, width: width, height: height) else {
            throw UpscaleError.badImage
        }
        let hasAlpha = stride(from: 3, to: source.count, by: 4).contains { source[$0] != 255 }
        if hasAlpha { try prepareTransparent(&source, width: width, height: height) }

        let tiling = UpscaleTiling(width: max(width, tile), height: max(height, tile), tile: tile)
        let canvas = Canvas(width: width * factor.rawValue, height: height * factor.rawValue,
                            band: UpscaleTiling.defaultBand * factor.rawValue)
        let output = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: canvas.width * canvas.height * 4)
        output.initialize(repeating: 255)
        var handedOff = false
        defer {
            if !handedOff {
                output.deallocate()
                released?()
            }
        }
        let count = tiling.lefts.count * tiling.tops.count
        var done = 0
        // Each row of tiles is blended into a strip (ramps across x), and the strip over the output (ramps across y):
        // a tile's edge then always lies where the tile after it has full weight, so no edge shows.
        for inputTop in tiling.tops {
            let top = inputTop * factor.rawValue, rows = min(outTile, canvas.height - top)
            var strip = [UInt8](repeating: 255, count: canvas.width * rows * 4)
            for inputLeft in tiling.lefts {
                if isCancelled() { throw CancellationError() }
                let planar = tileInput(source, width: width, height: height, origin: (inputLeft, inputTop), side: tile)
                let bytes = try upscaledTile(planar, model: model, side: outTile)
                canvas.blendAcross(bytes, side: outTile, rows: rows, at: inputLeft * factor.rawValue, into: &strip)
                done += 1
                progress(Double(done) / Double(count + 1))
            }
            canvas.blendDown(strip, rows: rows, at: top, into: output)
        }
        if hasAlpha { try finishTransparent(output, source: source, width: width, height: height, canvas: canvas) }
        // From here the buffer is `image(owning:)`'s, which frees it on every path: never again here.
        handedOff = true
        guard let result = Self.image(owning: output, width: canvas.width, height: canvas.height, makeImage: makeImage,
                                      released: released) else {
            throw UpscaleError.badImage
        }
        progress(1)
        return result
    }

    /// One tile through the model, as opaque RGBA bytes `side` pixels square (halved with Lanczos for ×2).
    private static func upscaledTile(_ planar: [Float], model: TileModel, side: Int) throws -> [UInt8] {
        let modelOut = model.tileSide * model.scale
        let result = try model.upscale(planar)
        guard result.count == 3 * modelOut * modelOut else { throw UpscaleError.badModelOutput }
        let bytes = rgba(fromPlanar: result, side: modelOut)
        guard modelOut != side else { return bytes }
        guard let scaled = Resample.rgba(bytes, width: modelOut, height: modelOut, toWidth: side, toHeight: side) else {
            throw UpscaleError.badImage
        }
        return scaled
    }

    /// An sRGB premultiplied RGBA image over `buffer`, which it always takes over: the buffer is freed exactly once,
    /// when the image's data is released, or at once when no image is made (the caller never frees it).
    static func image(owning buffer: UnsafeMutableBufferPointer<UInt8>, width: Int, height: Int,
                      makeImage: MakeImage = Self.makeImage, released: (@Sendable () -> Void)? = nil) -> CGImage? {
        guard let base = buffer.baseAddress, buffer.count == width * height * 4 else {
            buffer.deallocate()
            released?()
            return nil
        }
        let info = released.map { Unmanaged.passRetained(ReleaseHook($0)).toOpaque() }
        guard let provider = CGDataProvider(dataInfo: info, data: base, size: buffer.count, releaseData: { info, data, _ in
            data.deallocate()
            if let info { Unmanaged<ReleaseHook>.fromOpaque(info).takeRetainedValue().call() }
        }) else {
            buffer.deallocate()
            if let info { Unmanaged<ReleaseHook>.fromOpaque(info).takeRetainedValue().call() }
            return nil
        }
        // If no image is made, the provider goes now and its release frees the buffer.
        return makeImage(provider, width, height)
    }

    static func makeImage(_ provider: CGDataProvider, width: Int, height: Int) -> CGImage? {
        CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Carries `released` through the provider's `dataInfo`.
    private final class ReleaseHook {
        let call: @Sendable () -> Void
        init(_ call: @escaping @Sendable () -> Void) { self.call = call }
    }

    // MARK: - Tiles

    /// The tile at `origin` as planar RGB 0…1; pixels past the image's edge repeat its last row or column.
    private static func tileInput(_ source: [UInt8], width: Int, height: Int, origin: (x: Int, y: Int),
                                  side: Int) -> [Float] {
        var crop = [UInt8](repeating: 0, count: side * side * 4)
        source.withUnsafeBufferPointer { source in
            crop.withUnsafeMutableBufferPointer { crop in
                for row in 0..<side {
                    let sourceRow = min(origin.y + row, height - 1) * width
                    let inside = max(0, min(side, width - origin.x))
                    let from = source.baseAddress! + (sourceRow + origin.x) * 4, into = crop.baseAddress! + row * side * 4
                    into.update(from: from, count: inside * 4)
                    // Padding: repeat the row's last pixel.
                    for col in inside..<side {
                        (into + col * 4).update(from: source.baseAddress! + (sourceRow + width - 1) * 4, count: 4)
                    }
                }
            }
        }
        var planar = [Float](repeating: 0, count: 3 * side * side)
        var alpha = [Float](repeating: 0, count: side * side)
        crop.withUnsafeMutableBytes { crop in
            planar.withUnsafeMutableBytes { planar in
                alpha.withUnsafeMutableBytes { alpha in
                    let plane = side * side * MemoryLayout<Float>.size
                    let rowBytes = side * MemoryLayout<Float>.size
                    var from = vImage_Buffer(data: crop.baseAddress, height: vImagePixelCount(side),
                                             width: vImagePixelCount(side), rowBytes: side * 4)
                    var planes = (0..<3).map {
                        vImage_Buffer(data: planar.baseAddress! + $0 * plane, height: vImagePixelCount(side),
                                      width: vImagePixelCount(side), rowBytes: rowBytes)
                    }
                    var rest = vImage_Buffer(data: alpha.baseAddress, height: vImagePixelCount(side),
                                             width: vImagePixelCount(side), rowBytes: rowBytes)
                    var maxima: [Float] = [1, 1, 1, 1], minima: [Float] = [0, 0, 0, 0]
                    _ = vImageConvert_ARGB8888toPlanarF(&from, &planes[0], &planes[1], &planes[2], &rest, &maxima,
                                                        &minima, vImage_Flags(kvImageNoFlags))
                }
            }
        }
        return planar
    }

    /// Planar RGB 0…1 (clamped) to opaque RGBA bytes.
    private static func rgba(fromPlanar planar: [Float], side: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        var input = planar
        var opaque = [Float](repeating: 1, count: side * side)
        input.withUnsafeMutableBytes { input in
            opaque.withUnsafeMutableBytes { opaque in
                bytes.withUnsafeMutableBytes { bytes in
                    let plane = side * side * MemoryLayout<Float>.size, rowBytes = side * MemoryLayout<Float>.size
                    var planes = (0..<3).map {
                        vImage_Buffer(data: input.baseAddress! + $0 * plane, height: vImagePixelCount(side),
                                      width: vImagePixelCount(side), rowBytes: rowBytes)
                    }
                    var alpha = vImage_Buffer(data: opaque.baseAddress, height: vImagePixelCount(side),
                                              width: vImagePixelCount(side), rowBytes: rowBytes)
                    var into = vImage_Buffer(data: bytes.baseAddress, height: vImagePixelCount(side),
                                             width: vImagePixelCount(side), rowBytes: side * 4)
                    var maxima: [Float] = [1, 1, 1, 1], minima: [Float] = [0, 0, 0, 0]
                    _ = vImageConvert_PlanarFToARGB8888(&planes[0], &planes[1], &planes[2], &alpha, &into, &maxima,
                                                        &minima, vImage_Flags(kvImageNoFlags))
                }
            }
        }
        return bytes
    }

    /// The output and its blend band, in output pixels.
    private struct Canvas {
        let width: Int
        let height: Int
        let band: Int

        /// Composites the first `rows` rows of a tile's RGB into a strip as wide as the output, over the tiles left of
        /// it, ramped across x; columns past the image's edge (padding) are dropped.
        func blendAcross(_ tile: [UInt8], side: Int, rows: Int, at left: Int, into strip: inout [UInt8]) {
            let cols = min(side, width - left)
            guard cols > 0 else { return }
            let weights = (0..<cols).map { UpscaleTiling.ramp($0, origin: left, band: band) }
            tile.withUnsafeBufferPointer { source in
                strip.withUnsafeMutableBufferPointer { target in
                    for row in 0..<rows {
                        Self.mix(source.baseAddress! + row * side * 4, into: target.baseAddress! + (row * width + left) * 4,
                                 count: cols) { weights[$0] }
                    }
                }
            }
        }

        /// Composites a strip's RGB over the output from row `top` down, ramped across y.
        func blendDown(_ strip: [UInt8], rows: Int, at top: Int, into target: UnsafeMutableBufferPointer<UInt8>) {
            strip.withUnsafeBufferPointer { source in
                for row in 0..<rows {
                    let weight = UpscaleTiling.ramp(row, origin: top, band: band)
                    Self.mix(source.baseAddress! + row * width * 4, into: target.baseAddress! + (top + row) * width * 4,
                             count: width) { _ in weight }
                }
            }
        }

        /// `count` RGBA pixels: target = target × (1 − w) + source × w per colour channel; where every weight from a
        /// pixel on is 1 (ramps only rise), the rest is copied whole, alpha too (tiles and strips are opaque).
        private static func mix(_ source: UnsafePointer<UInt8>, into target: UnsafeMutablePointer<UInt8>, count: Int,
                                weight: (Int) -> Float) {
            var pixel = 0
            while pixel < count {
                let amount = weight(pixel)
                if amount >= 1 { break }
                for channel in pixel * 4..<pixel * 4 + 3 {
                    let mixed = Float(target[channel]) * (1 - amount) + Float(source[channel]) * amount
                    target[channel] = UInt8(min(max(mixed.rounded(), 0), 255))
                }
                pixel += 1
            }
            guard pixel < count else { return }
            (target + pixel * 4).update(from: source + pixel * 4, count: (count - pixel) * 4)
        }
    }

    // MARK: - Transparency

    /// Unpremultiplies the colour, then gives fully transparent pixels the colour of the nearest visible one in their
    /// row (or, for an empty row, the nearest row with any), so resampling never mixes in black.
    private static func prepareTransparent(_ source: inout [UInt8], width: Int, height: Int) throws {
        let failed = source.withUnsafeMutableBytes { bytes -> Bool in
            var buffer = vImage_Buffer(data: bytes.baseAddress, height: vImagePixelCount(height),
                                       width: vImagePixelCount(width), rowBytes: width * 4)
            return vImageUnpremultiplyData_RGBA8888(&buffer, &buffer, vImage_Flags(kvImageNoFlags)) != kvImageNoError
        }
        if failed { throw UpscaleError.badImage }
        let filled = (0..<height).filter { spreadColour(inRow: $0, of: &source, width: width) }
        guard !filled.isEmpty else { return }
        let isFilled = Set(filled)
        for row in 0..<height where !isFilled.contains(row) {
            guard let from = filled.min(by: { abs($0 - row) < abs($1 - row) }) else { continue }
            for col in 0..<width {
                let target = (row * width + col) * 4, origin = (from * width + col) * 4
                for channel in 0..<3 { source[target + channel] = source[origin + channel] }
            }
        }
    }

    /// Fills the row's fully transparent pixels with the colour of the nearest pixel with any alpha; false when the
    /// row has none.
    private static func spreadColour(inRow row: Int, of source: inout [UInt8], width: Int) -> Bool {
        let start = row * width
        var nearestLeft = [Int](repeating: -1, count: width)
        var last = -1
        for col in 0..<width {
            if source[(start + col) * 4 + 3] > 0 { last = col }
            nearestLeft[col] = last
        }
        guard last >= 0 else { return false }
        var nextRight = -1
        for col in stride(from: width - 1, through: 0, by: -1) {
            if source[(start + col) * 4 + 3] > 0 { nextRight = col; continue }
            let left = nearestLeft[col]
            let from = left < 0 ? nextRight : nextRight < 0 ? left : (col - left <= nextRight - col ? left : nextRight)
            for channel in 0..<3 { source[(start + col) * 4 + channel] = source[(start + from) * 4 + channel] }
        }
        return true
    }

    /// Scales the source's alpha to the output on its own and premultiplies the colour by it.
    private static func finishTransparent(_ output: UnsafeMutableBufferPointer<UInt8>, source: [UInt8], width: Int,
                                          height: Int, canvas: Canvas) throws {
        let alpha = stride(from: 3, to: source.count, by: 4).map { source[$0] }
        guard let scaled = Resample.planar8(alpha, width: width, height: height, toWidth: canvas.width,
                                            toHeight: canvas.height) else { throw UpscaleError.badImage }
        for index in 0..<scaled.count { output[index * 4 + 3] = scaled[index] }
        var buffer = vImage_Buffer(data: output.baseAddress, height: vImagePixelCount(canvas.height),
                                   width: vImagePixelCount(canvas.width), rowBytes: canvas.width * 4)
        if vImagePremultiplyData_RGBA8888(&buffer, &buffer, vImage_Flags(kvImageNoFlags)) != kvImageNoError {
            throw UpscaleError.badImage
        }
    }
}

/// vImage's high-quality (Lanczos) resampling of 8-bit buffers, rows top to bottom.
enum Resample {
    static func rgba(_ bytes: [UInt8], width: Int, height: Int, toWidth: Int, toHeight: Int) -> [UInt8]? {
        scale(bytes, from: (width, height), to: (toWidth, toHeight), channels: 4)
    }

    static func planar8(_ bytes: [UInt8], width: Int, height: Int, toWidth: Int, toHeight: Int) -> [UInt8]? {
        scale(bytes, from: (width, height), to: (toWidth, toHeight), channels: 1)
    }

    private static func scale(_ bytes: [UInt8], from size: (width: Int, height: Int), to target: (width: Int, height: Int),
                              channels: Int) -> [UInt8]? {
        let (width, height) = size, (toWidth, toHeight) = target
        guard bytes.count == width * height * channels else { return nil }
        var source = bytes
        var result = [UInt8](repeating: 0, count: toWidth * toHeight * channels)
        let error = source.withUnsafeMutableBytes { input in
            result.withUnsafeMutableBytes { output -> vImage_Error in
                var from = vImage_Buffer(data: input.baseAddress, height: vImagePixelCount(height),
                                         width: vImagePixelCount(width), rowBytes: width * channels)
                var into = vImage_Buffer(data: output.baseAddress, height: vImagePixelCount(toHeight),
                                         width: vImagePixelCount(toWidth), rowBytes: toWidth * channels)
                let flags = vImage_Flags(kvImageHighQualityResampling)
                return channels == 4 ? vImageScale_ARGB8888(&from, &into, nil, flags)
                    : vImageScale_Planar8(&from, &into, nil, flags)
            }
        }
        return error == kvImageNoError ? result : nil
    }
}
