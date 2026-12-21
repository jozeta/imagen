import CoreGraphics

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
        let width = Int(size.width), height = Int(size.height)
        guard width > 0, height > 0, let ctx = greyContext(width: width, height: height, data: nil) else { throw MaskError.empty }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Flip so that y points down, like image rows.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setAllowsAntialiasing(false)
        for stroke in strokes where !stroke.points.isEmpty && stroke.radius > 0 {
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
        guard let image = ctx.makeImage(), bounds(of: image) != nil else { throw MaskError.empty }
        return image
    }

    /// The smallest rectangle (pixel coordinates, origin top left) that holds every non-zero mask pixel, or nil when all are zero.
    public static func bounds(of mask: CGImage) -> CGRect? {
        let width = mask.width, height = mask.height
        var bytes = [UInt8](repeating: 0, count: width * height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = greyContext(width: width, height: height, data: buffer.baseAddress) else { return false }
            ctx.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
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
