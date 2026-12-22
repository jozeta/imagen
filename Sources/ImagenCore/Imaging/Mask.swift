import CoreGraphics
import Foundation

/// One brush stroke, in image pixel coordinates (origin top left, y pointing down).
public struct BrushStroke: Equatable, Sendable {
    public var points: [CGPoint]
    public var radius: CGFloat
    public var erases: Bool

    public init(points: [CGPoint], radius: CGFloat, erases: Bool) {
        self.points = points
        self.radius = radius
        self.erases = erases
    }
}

public enum MaskError: Error, Equatable {
    /// Nothing is painted: there are no strokes, or erasing strokes cancelled all of them.
    case empty
}

public enum Mask {
    /// Renders strokes into an 8-bit grey mask the size of the image: 255 where the image is to be edited, 0 elsewhere.
    /// Strokes apply in order, so an erasing stroke clears what earlier strokes painted.
    public static func render(_ strokes: [BrushStroke], size: CGSize) throws -> CGImage {
        try render(strokes.map(MaskLayer.stroke), size: size)
    }

    /// Renders mask layers in order into one 8-bit grey mask the size of the image: a painting stroke or region sets
    /// 255, an erasing one 0. Paint regions are dilated by `RegionMask.dilation(forLongSide:)`, erasing regions not (so
    /// a kept object's margin survives where it touches a removed one). `MaskError.empty` when nothing is left.
    /// (Disfavoured so that an empty literal, `render([], size:)`, still means no strokes.)
    @_disfavoredOverload
    public static func render(_ layers: [MaskLayer], size: CGSize) throws -> CGImage {
        let width = Int(size.width), height = Int(size.height)
        guard width > 0, height > 0 else { throw MaskError.empty }
        var pixels = [UInt8](repeating: 0, count: width * height)
        let dilation = RegionMask.dilation(forLongSide: max(width, height))
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = greyContext(width: width, height: height, data: buffer.baseAddress) else { return false }
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            // Flip so that y points down, like image rows.
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1, y: -1)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setAllowsAntialiasing(false)
            let bytes = buffer.bindMemory(to: UInt8.self)
            for layer in layers {
                switch layer {
                case let .stroke(stroke):
                    draw(stroke, in: ctx)
                case let .region(region, erases):
                    // The context draws straight into `bytes`, whose first row is the image's top row.
                    ctx.flush()
                    merge(region.rasterize(width: width, height: height, dilation: erases ? 0 : dilation), into: bytes,
                          erases: erases)
                }
            }
            ctx.flush()
            return true
        }
        guard drawn, let image = greyImage(pixels, width: width, height: height), bounds(of: image) != nil else {
            throw MaskError.empty
        }
        return image
    }

    private static func draw(_ stroke: BrushStroke, in ctx: CGContext) {
        guard !stroke.points.isEmpty && stroke.radius > 0 else { return }
        let value: CGFloat = stroke.erases ? 0 : 1
        ctx.setFillColor(gray: value, alpha: 1)
        ctx.setStrokeColor(gray: value, alpha: 1)
        ctx.setLineWidth(stroke.radius * 2)
        if stroke.points.count == 1, let point = stroke.points.first {
            ctx.fillEllipse(in: CGRect(x: point.x - stroke.radius, y: point.y - stroke.radius,
                                       width: stroke.radius * 2, height: stroke.radius * 2))
        } else {
            ctx.addLines(between: stroke.points)
            ctx.strokePath()
        }
    }

    /// Paint sets 255 where the region is in; erase sets 0 there.
    private static func merge(_ region: [UInt8], into bytes: UnsafeMutableBufferPointer<UInt8>, erases: Bool) {
        let value: UInt8 = erases ? 0 : 255
        region.withUnsafeBufferPointer { inside in
            for index in 0..<min(inside.count, bytes.count) where inside[index] == 255 { bytes[index] = value }
        }
    }

    static func greyImage(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// The mask's grey values, one byte per pixel, rows top to bottom.
    static func greyBytes(of mask: CGImage) -> [UInt8]? {
        let width = mask.width, height = mask.height
        var bytes = [UInt8](repeating: 0, count: width * height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = greyContext(width: width, height: height, data: buffer.baseAddress) else { return false }
            ctx.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? bytes : nil
    }

    /// The smallest rectangle (pixel coordinates, origin top left) that holds every non-zero mask pixel, or nil when all are zero.
    public static func bounds(of mask: CGImage) -> CGRect? {
        let width = mask.width, height = mask.height
        guard let bytes = greyBytes(of: mask) else { return nil }
        var minX = width, minY = height, maxX = -1, maxY = -1
        for row in 0..<height {
            let base = row * width
            for column in 0..<width where bytes[base + column] != 0 {
                minX = min(minX, column)
                maxX = max(maxX, column)
                minY = min(minY, row)
                maxY = max(maxY, row)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    static func greyContext(width: Int, height: Int, data: UnsafeMutableRawPointer?) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    }
}
