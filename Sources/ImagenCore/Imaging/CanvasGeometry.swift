import CoreGraphics

/// Where an image sits when it is fitted (aspect-fit, centred) into a view, then zoomed about the view's centre and
/// panned (`CanvasZoom`), and how points move between the view and the image's pixels. Both use a top-left origin with
/// y pointing down; image points are continuous, so (0, 0) is the image's top left corner and (width, height) its
/// bottom right corner.
public struct CanvasGeometry: Equatable, Sendable {
    public let imageSize: CGSize
    public let viewSize: CGSize
    public let zoom: CanvasZoom

    public init(imageSize: CGSize, viewSize: CGSize, zoom: CanvasZoom = .fit) {
        self.imageSize = imageSize
        self.viewSize = viewSize
        self.zoom = zoom
    }

    /// View points per image pixel when fitted; zero when either size is empty.
    public var fitScale: CGFloat {
        guard imageSize.width > 0, imageSize.height > 0, viewSize.width > 0, viewSize.height > 0 else { return 0 }
        return min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
    }

    /// View points per image pixel, zoom included; zero when either size is empty.
    public var scale: CGFloat { fitScale * zoom.scale }

    /// The image's rectangle in the view: centred, then moved by the zoom's offset.
    public var imageFrame: CGRect {
        let width = imageSize.width * scale, height = imageSize.height * scale
        return CGRect(x: (viewSize.width - width) / 2 + zoom.offset.width,
                      y: (viewSize.height - height) / 2 + zoom.offset.height, width: width, height: height)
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

/// How far a canvas is zoomed in from fitted (`scale`, 1…16) and where it is panned to (`offset`, in view points, the
/// image's centre from the view's). The image never pans off: on an axis where it is larger than the view it keeps
/// covering it, on one where it is smaller it stays centred.
public struct CanvasZoom: Equatable, Sendable {
    public static let minimum: CGFloat = 1
    public static let maximum: CGFloat = 16
    /// Fitted and centred.
    public static let fit = CanvasZoom()

    public var scale: CGFloat
    public var offset: CGSize

    public init(scale: CGFloat = 1, offset: CGSize = .zero) {
        self.scale = scale
        self.offset = offset
    }

    public var isFit: Bool { self == .fit }

    /// Zoomed by `factor` with the image point under `anchor` (a view point: the pinch or the pointer) kept there.
    public func zoomed(by factor: CGFloat, around anchor: CGPoint, imageSize: CGSize, viewSize: CGSize) -> CanvasZoom {
        guard factor.isFinite, factor > 0 else { return self }
        let target = min(max(scale * factor, Self.minimum), Self.maximum)
        let applied = target / scale
        // The anchor's distance from the image centre grows by the applied factor; the centre moves to keep it put.
        let centre = CGPoint(x: viewSize.width / 2 + offset.width, y: viewSize.height / 2 + offset.height)
        let newCentre = CGPoint(x: anchor.x - (anchor.x - centre.x) * applied, y: anchor.y - (anchor.y - centre.y) * applied)
        let moved = CanvasZoom(scale: target, offset: CGSize(width: newCentre.x - viewSize.width / 2,
                                                             height: newCentre.y - viewSize.height / 2))
        return moved.clamped(imageSize: imageSize, viewSize: viewSize)
    }

    /// Moved by `delta` view points, kept within the image's edges.
    public func panned(by delta: CGSize, imageSize: CGSize, viewSize: CGSize) -> CanvasZoom {
        CanvasZoom(scale: scale, offset: CGSize(width: offset.width + delta.width, height: offset.height + delta.height))
            .clamped(imageSize: imageSize, viewSize: viewSize)
    }

    /// Twice as close, about the view's centre (⌘+).
    public func steppedIn(imageSize: CGSize, viewSize: CGSize) -> CanvasZoom {
        zoomed(by: 2, around: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2), imageSize: imageSize,
               viewSize: viewSize)
    }

    /// Half as close, about the view's centre (⌘−).
    public func steppedOut(imageSize: CGSize, viewSize: CGSize) -> CanvasZoom {
        zoomed(by: 0.5, around: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2), imageSize: imageSize,
               viewSize: viewSize)
    }

    /// The zoom as a percentage of the image's actual pixels (100 = one view point per pixel), rounded.
    public func percent(imageSize: CGSize, viewSize: CGSize) -> Int {
        Int((CanvasGeometry(imageSize: imageSize, viewSize: viewSize, zoom: self).scale * 100).rounded())
    }

    /// The offset limited so the image keeps covering the view on each axis where it is larger, and centred where not.
    public func clamped(imageSize: CGSize, viewSize: CGSize) -> CanvasZoom {
        let fitted = CanvasGeometry(imageSize: imageSize, viewSize: viewSize).fitScale
        func limit(_ value: CGFloat, image: CGFloat, view: CGFloat) -> CGFloat {
            let room = max(0, (image * fitted * scale - view) / 2)
            return min(max(value, -room), room)
        }
        let clamped = CGSize(width: limit(offset.width, image: imageSize.width, view: viewSize.width),
                             height: limit(offset.height, image: imageSize.height, view: viewSize.height))
        return scale <= Self.minimum ? .fit : CanvasZoom(scale: scale, offset: clamped)
    }
}
