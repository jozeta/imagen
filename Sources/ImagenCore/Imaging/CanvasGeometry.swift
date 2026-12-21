import CoreGraphics

/// Where an image sits when it is fitted (aspect-fit, centred) into a view, and how points move between the view and
/// the image's pixels. Both use a top-left origin with y pointing down; image points are continuous, so (0, 0) is the
/// image's top left corner and (width, height) its bottom right corner.
public struct CanvasGeometry: Equatable, Sendable {
    public let imageSize: CGSize
    public let viewSize: CGSize

    public init(imageSize: CGSize, viewSize: CGSize) {
        self.imageSize = imageSize
        self.viewSize = viewSize
    }

    /// View points per image pixel; zero when either size is empty.
    public var scale: CGFloat {
        guard imageSize.width > 0, imageSize.height > 0, viewSize.width > 0, viewSize.height > 0 else { return 0 }
        return min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
    }

    /// The image's rectangle in the view.
    public var imageFrame: CGRect {
        let width = imageSize.width * scale, height = imageSize.height * scale
        return CGRect(x: (viewSize.width - width) / 2, y: (viewSize.height - height) / 2, width: width, height: height)
    }

    /// The image pixel under a view point, or nil when the point is off the image (a stroke doesn't start there).
    public func imagePoint(for viewPoint: CGPoint) -> CGPoint? {
        guard scale > 0, isOnImage(viewPoint) else { return nil }
        return unclamped(viewPoint)
    }

    /// The image pixel under a view point, held at the image's edge when the point is off the image (a stroke that
    /// wanders out keeps painting along the edge).
    public func clampedImagePoint(for viewPoint: CGPoint) -> CGPoint {
        guard scale > 0 else { return .zero }
        let point = unclamped(viewPoint)
        return CGPoint(x: min(max(point.x, 0), imageSize.width), y: min(max(point.y, 0), imageSize.height))
    }

    /// Where an image pixel is in the view.
    public func viewPoint(for imagePoint: CGPoint) -> CGPoint {
        let frame = imageFrame
        return CGPoint(x: frame.minX + imagePoint.x * scale, y: frame.minY + imagePoint.y * scale)
    }

    /// A length in image pixels (a brush radius) as view points.
    public func viewLength(_ imageLength: CGFloat) -> CGFloat {
        imageLength * scale
    }

    private func unclamped(_ viewPoint: CGPoint) -> CGPoint {
        let frame = imageFrame
        return CGPoint(x: (viewPoint.x - frame.minX) / scale, y: (viewPoint.y - frame.minY) / scale)
    }

    /// Edges included (`CGRect.contains` leaves out the right and bottom ones).
    private func isOnImage(_ point: CGPoint) -> Bool {
        let frame = imageFrame
        return point.x >= frame.minX && point.x <= frame.maxX && point.y >= frame.minY && point.y <= frame.maxY
    }
}
