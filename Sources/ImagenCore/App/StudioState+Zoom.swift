import CoreGraphics
import Foundation

/// Zoom and pan for the canvas on screen (the edit canvas or a finished image): the View menu's Zoom In (⌘+), Zoom Out
/// (⌘−) and Zoom to Fit (⌘0), a trackpad pinch, and two-finger scrolling. The canvas reports its image and view sizes
/// as it lays out; a different image starts fitted, a resized window keeps the zoom.
extension StudioState {
    /// A canvas with an image is on screen.
    public var canZoom: Bool { zoomCanvas != nil }

    /// The zoom as a percentage of the image's actual pixels; nil without a canvas.
    public var zoomPercent: Int? {
        zoomCanvas.map { zoom.percent(imageSize: $0.imageSize, viewSize: $0.viewSize) }
    }

    /// The canvas on screen's size in points; nil without one.
    public var zoomViewSize: CGSize? { zoomCanvas?.viewSize }

    /// A canvas (`canvas`, its own token) laid out showing `image` (anything that tells one image from another). A
    /// different image, or one of another size, starts fitted; a resized canvas keeps the zoom.
    public func canvasLaidOut(imageSize: CGSize, viewSize: CGSize, image: AnyHashable, canvas: UUID) {
        let previous = zoomCanvas
        zoomCanvas = ZoomCanvas(imageSize: imageSize, viewSize: viewSize, image: image, token: canvas)
        if previous?.imageSize != imageSize || previous?.image != image {
            zoom = .fit
        } else if previous?.viewSize != viewSize {
            zoom = zoom.clamped(imageSize: imageSize, viewSize: viewSize)
        }
    }

    /// The canvas `canvas` left the screen; nothing changes when another canvas has laid out since.
    public func canvasGone(_ canvas: UUID) {
        guard zoomCanvas?.token == canvas else { return }
        zoomCanvas = nil
        zoom = .fit
    }

    public func zoomIn() {
        guard let canvas = zoomCanvas else { return }
        zoom = zoom.steppedIn(imageSize: canvas.imageSize, viewSize: canvas.viewSize)
    }

    public func zoomOut() {
        guard let canvas = zoomCanvas else { return }
        zoom = zoom.steppedOut(imageSize: canvas.imageSize, viewSize: canvas.viewSize)
    }

    public func zoomToFit() {
        zoom = .fit
    }

    /// A pinch (or ⌘-scroll) by `factor`, keeping the image under `anchor` (a view point) in place.
    public func pinch(by factor: CGFloat, around anchor: CGPoint) {
        guard let canvas = zoomCanvas else { return }
        zoom = zoom.zoomed(by: factor, around: anchor, imageSize: canvas.imageSize, viewSize: canvas.viewSize)
    }

    /// Two-finger scrolling: moves the image by `delta` view points.
    public func pan(by delta: CGSize) {
        guard let canvas = zoomCanvas else { return }
        zoom = zoom.panned(by: delta, imageSize: canvas.imageSize, viewSize: canvas.viewSize)
    }
}

/// The canvas on screen: its image and view sizes, which image it shows, and its token.
struct ZoomCanvas: Equatable {
    var imageSize: CGSize
    var viewSize: CGSize
    var image: AnyHashable
    var token: UUID
}
