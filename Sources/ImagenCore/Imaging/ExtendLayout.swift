import CoreGraphics
import Foundation

/// The shape Extend grows the opened image to. Raw values are stored (PNG metadata): never rename one.
public enum ExtendLayout: String, Codable, CaseIterable, Sendable {
    case wider, taller, square, zoomOut

    public var displayName: String {
        switch self {
        case .wider: return "Wider 16:9"
        case .taller: return "Taller 9:16"
        case .square: return "Square"
        case .zoomOut: return "Zoom out"
        }
    }
}

/// Why a layout can't be used on an image.
public enum ExtendUnavailable: Error, Equatable, Sendable {
    /// The layout would grow the image by less than `ExtendGeometry.minimumGrowth` (it already has that shape or is
    /// wider/taller than it).
    case alreadyThatShape
    /// The image would be under `Compositor.minimumSourceSide` pixels on its short side at the work size.
    case imageTooThin
    /// The image is under `Compositor.minimumSourceSide` pixels on a side.
    case imageTooSmall
    /// A canvas the model gets (Zoom out's first pass: as tall as the image, 1.5 × as wide) would be under
    /// `Compositor.minimumModelSide` on its short side, even scaled up as far as the work side allows.
    case canvasTooThin
}

/// A side of the canvas that new picture is drawn on.
public enum ExtendEdge: Hashable, Sendable {
    case top, bottom, left, right
}

/// One model run of an Extend: the canvas it works on, where its source sits in it (whole pixels), and the sides that
/// grow. Pass 1's source is the opened image's work copy; Zoom out's pass 2's source is pass 1's raw output.
public struct ExtendPass: Equatable, Sendable {
    public let canvas: CGSize
    public let sourceRect: CGRect
    public let growing: Set<ExtendEdge>
}

/// Where everything goes for one Extend, decided before anything loads (Extend spec, "Layouts and geometry").
///
/// The target canvas at the original's scale has the original centred; Wider / Taller / Square grow only the axis that
/// is short of the preset's aspect, Zoom out grows every side by 25 %. The work canvas (what the model makes) has
/// sides that are multiples of 32, at most `side`; on a side that doesn't grow, the work source fills it exactly, so
/// its strip is 0. The final image is the work canvas at the original's scale (÷ `scale`), scaled down as a whole when
/// over `maxOutputPixels` (`outputScale`).
public struct ExtendGeometry: Equatable, Sendable {
    /// The saved image's size.
    public let finalSize: CGSize
    /// Where the original goes in the saved image: its own size unless the output was capped (`outputScale`).
    public let originalRect: CGRect
    /// Work pixels per original pixel (k).
    public let scale: Double
    /// Saved pixels per original pixel: 1, or less when the output was capped at `maxOutputPixels`.
    public let outputScale: Double
    /// The model's canvas, sides multiples of 32.
    public let workCanvas: CGSize
    /// The original's work copy in the work canvas.
    public let workSourceRect: CGRect
    /// One pass, or two for Zoom out (sides, then top and bottom).
    public let passes: [ExtendPass]
    /// The blend ramp inside the kept image on each side that grows, in work pixels.
    public let ramp: Int

    /// The blend ramp in work pixels (Extend spike).
    /// The largest saved image, in pixels: a PNG of it (at most 4 bytes a pixel) stays under
    /// `ImageLoader.defaultMaxBytes`, so the result can always be opened again (a test checks).
    public static let maxOutputPixels = 64_000_000
    public static let rampWidth = 32
    /// A layout must grow its axis by at least this fraction to be offered.
    public static let minimumGrowth = 0.02
    private static let alignment = 32

    /// What the studio offers: every layout, nil where it can be used.
    public static func availability(source: CGSize, side: Int) -> [ExtendLayout: ExtendUnavailable?] {
        Dictionary(uniqueKeysWithValues: ExtendLayout.allCases.map { layout in
            switch plan(source: source, layout: layout, side: side) {
            case .success: return (layout, nil)
            case let .failure(reason): return (layout, reason)
            }
        })
    }

    public static func plan(source: CGSize, layout: ExtendLayout, side: Int) -> Result<ExtendGeometry, ExtendUnavailable> {
        let width = Double(source.width), height = Double(source.height)
        let minimum = Double(Compositor.minimumSourceSide)
        guard width >= minimum, height >= minimum else { return .failure(.imageTooSmall) }
        guard let target = target(width: width, height: height, layout: layout) else {
            return .failure(.alreadyThatShape)
        }
        return work(width: width, height: height, target: target, layout: layout, side: side)
            .flatMap { finish($0, width: width, height: height, layout: layout) }
    }

    // MARK: - Steps

    /// The target canvas at the original's scale, or nil when the layout wouldn't grow the image enough.
    private static func target(width: Double, height: Double, layout: ExtendLayout) -> (width: Double, height: Double)? {
        let target: (width: Double, height: Double)
        switch layout {
        case .wider: target = (max(width, height * 16 / 9), height)
        case .taller: target = (width, max(height, width * 16 / 9))
        case .square: target = (max(width, height), max(width, height))
        case .zoomOut: return (width * 1.5, height * 1.5)
        }
        let growth = max(target.width / width, target.height / height) - 1
        return growth >= minimumGrowth ? target : nil
    }

    /// The work sizes on one axis: the source's work copy and the canvas around it.
    private struct Axis {
        var source: Int
        var canvas: Int
        var grows: Bool
    }

    private struct Work {
        let scale: Double
        let horizontal: Axis
        let vertical: Axis
    }

    /// Picks the work scale. The anchor axis (the one that doesn't grow; Zoom out's vertical, which pass 1 doesn't
    /// grow) has a work source that is a multiple of 32, so the canvas fits it exactly there. The scale is the side's,
    /// never above the original's, except to bring a small canvas's short side (Zoom out: its first pass's) up toward
    /// 256 (as far as the side allows).
    private static func work(width: Double, height: Double, target: (width: Double, height: Double),
                             layout: ExtendLayout, side: Int) -> Result<Work, ExtendUnavailable> {
        let growsHorizontally = target.width > width, growsVertically = target.height > height
        let anchorIsVertical = layout == .zoomOut || !growsVertically
        let anchorLength = anchorIsVertical ? height : width
        let targetLong = max(target.width, target.height)
        // The smallest canvas the model gets: Zoom out's first pass is only as tall as the source.
        let shortest = layout == .zoomOut ? min(target.width, height) : min(target.width, target.height)
        var preferred = min(1, Double(side) / targetLong)
        let modelSide = Double(Compositor.minimumModelSide)
        if shortest * preferred < modelSide { preferred = min(modelSide / shortest, Double(side) / targetLong) }
        let first = anchorLength * preferred / Double(alignment)
        var anchor = (preferred > 1 ? first.rounded(.up) : first.rounded(.down)) * Double(alignment)
        while anchor >= Double(alignment) {
            let scale = anchor / anchorLength
            let horizontal = axis(length: width, target: target.width, scale: scale, grows: growsHorizontally,
                                  anchor: anchorIsVertical ? nil : Int(anchor))
            let vertical = axis(length: height, target: target.height, scale: scale, grows: growsVertically,
                                anchor: anchorIsVertical ? Int(anchor) : nil)
            if horizontal.canvas <= side, vertical.canvas <= side {
                guard min(horizontal.source, vertical.source) >= Compositor.minimumSourceSide else {
                    return .failure(.imageTooThin)
                }
                // Zoom out's first pass is only as tall as the source; every canvas must be a model size.
                let firstHeight = layout == .zoomOut ? vertical.source : vertical.canvas
                guard min(horizontal.canvas, firstHeight, vertical.canvas) >= Compositor.minimumModelSide else {
                    return .failure(.canvasTooThin)
                }
                return .success(Work(scale: scale, horizontal: horizontal, vertical: vertical))
            }
            anchor -= Double(alignment)
        }
        return .failure(.imageTooThin)
    }

    /// One axis at the work scale: a growing axis's canvas is the target rounded to the nearest multiple of 32, but
    /// always at least 1 px wider than the source on both ends.
    private static func axis(length: Double, target: Double, scale: Double, grows: Bool, anchor: Int?) -> Axis {
        let source = anchor ?? max(1, Int((length * scale).rounded()))
        guard grows else { return Axis(source: source, canvas: source, grows: false) }
        var canvas = Int((target * scale / Double(alignment)).rounded()) * alignment
        if canvas < source + 2 { canvas = (source + 2 + alignment - 1) / alignment * alignment }
        return Axis(source: source, canvas: canvas, grows: true)
    }

    /// The final canvas, the original's place in it, the passes and the `maxOutputPixels` cap.
    private static func finish(_ work: Work, width: Double, height: Double,
                               layout: ExtendLayout) -> Result<ExtendGeometry, ExtendUnavailable> {
        let horizontal = work.horizontal, vertical = work.vertical
        let offsetX = (horizontal.canvas - horizontal.source) / 2, offsetY = (vertical.canvas - vertical.source) / 2
        let workCanvas = CGSize(width: horizontal.canvas, height: vertical.canvas)
        let workSourceRect = CGRect(x: offsetX, y: offsetY, width: horizontal.source, height: vertical.source)

        // At the original's scale: a side that doesn't grow keeps the original's length exactly.
        func full(_ axis: Axis, length: Double) -> Double {
            axis.grows ? max(length + 1, (Double(axis.canvas) / work.scale).rounded()) : length
        }
        let fullWidth = full(horizontal, length: width), fullHeight = full(vertical, length: height)
        let fullX = min(fullWidth - width, max(0, (Double(offsetX) / work.scale).rounded()))
        let fullY = min(fullHeight - height, max(0, (Double(offsetY) / work.scale).rounded()))

        let cap = Double(maxOutputPixels)
        let outputScale = fullWidth * fullHeight > cap ? (cap / (fullWidth * fullHeight)).squareRoot() : 1
        let finalSize: CGSize
        let originalRect: CGRect
        if outputScale < 1 {
            finalSize = CGSize(width: (fullWidth * outputScale).rounded(.down), height: (fullHeight * outputScale).rounded(.down))
            let size = CGSize(width: min(finalSize.width, (width * outputScale).rounded()),
                              height: min(finalSize.height, (height * outputScale).rounded()))
            originalRect = CGRect(x: min(finalSize.width - size.width, (fullX * outputScale).rounded()),
                                  y: min(finalSize.height - size.height, (fullY * outputScale).rounded()),
                                  width: size.width, height: size.height)
        } else {
            finalSize = CGSize(width: fullWidth, height: fullHeight)
            originalRect = CGRect(x: fullX, y: fullY, width: width, height: height)
        }

        let passes: [ExtendPass]
        if layout == .zoomOut {
            let sides = CGSize(width: horizontal.canvas, height: vertical.source)
            passes = [
                ExtendPass(canvas: sides, sourceRect: CGRect(x: offsetX, y: 0, width: horizontal.source, height: vertical.source),
                           growing: [.left, .right]),
                ExtendPass(canvas: workCanvas, sourceRect: CGRect(origin: CGPoint(x: 0, y: offsetY), size: sides),
                           growing: [.top, .bottom]),
            ]
        } else {
            let growing: Set<ExtendEdge> = horizontal.grows ? [.left, .right] : [.top, .bottom]
            passes = [ExtendPass(canvas: workCanvas, sourceRect: workSourceRect, growing: growing)]
        }
        return .success(ExtendGeometry(finalSize: finalSize, originalRect: originalRect, scale: work.scale,
                                       outputScale: outputScale, workCanvas: workCanvas, workSourceRect: workSourceRect,
                                       passes: passes, ramp: rampWidth))
    }
}
