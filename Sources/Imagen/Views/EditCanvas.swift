import ImagenCore
import SwiftUI

/// The image being edited, fitted to the canvas, with its mask as a translucent accent overlay. In Replace and Remove
/// a drag paints (or erases) the mask with the Brush tool; strokes are stored in image pixels, so the mask fits the
/// full-size image. With the Select tool a click outlines what is under it (Shift adds, Option takes away), and the
/// arrow keys move a crosshair that Return clicks.
/// Edit by instruction shows the image without the brush; Extend shows it inside a dashed outline of the size it will
/// grow to, the new area hatched. The canvas takes keyboard focus when an image opens and
/// when a stroke starts, and then handles the brush keys: [ and ] (size), E (brush or eraser) and S (brush or Select).
struct EditCanvas: View {
    @Bindable var state: StudioState
    let source: CGImage
    var focus: FocusState<EditFocus?>.Binding

    /// The stroke being drawn, in image pixels; empty between strokes.
    @State private var points: [CGPoint] = []
    /// The current drag started off the image, so it paints nothing.
    @State private var ignoringDrag = false
    /// The pointer over the image, in view points, for the brush outline.
    @State private var pointer: CGPoint?

    private var masks: Bool { state.editTask == .replace || state.editTask == .remove || state.editTask == .create }
    private var brushes: Bool { masks && !state.isRunning && state.maskTool == .brush }
    /// The Select tool takes clicks on the canvas.
    private var selects: Bool { masks && state.maskTool == .select }
    /// Which of the two gestures take events (`.none` on the outer click would switch the inner brush off too).
    private var reach: (brush: GestureReach, click: GestureReach) {
        CanvasGestures.reach(brushes: brushes, selects: selects)
    }

    private static func mask(_ reach: GestureReach) -> GestureMask {
        switch reach {
        case .enabled: return .all
        case .childrenOnly: return .subviews
        }
    }

    /// Region previews already drawn, so hovering doesn't redraw them.
    @State private var previews = RegionPreviews()
    /// Extend's plan for the chosen layout, while Extend is chosen.
    private var extendPlan: ExtendGeometry? { state.editTask == .extend ? state.extendGeometry : nil }
    /// The size the image grows to, while Extend is chosen.
    private var growth: CGSize? { extendPlan?.finalSize }

    var body: some View {
        GeometryReader { proxy in
            let geometry = CanvasGeometry(imageSize: CGSize(width: source.width, height: source.height),
                                          viewSize: proxy.size, zoom: state.zoom)
            let preview = extendPlan.map {
                ExtendPreview.frames(final: $0.finalSize, original: $0.originalRect, viewSize: proxy.size, zoom: state.zoom)
            }
            let frame = preview?.image ?? geometry.imageFrame
            ZStack(alignment: .topLeading) {
                if let preview {
                    ExtendOutline(canvas: preview.canvas, image: preview.image)
                }
                Image(decorative: source, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                if masks {
                    MaskOverlay(layers: shownLayers, geometry: geometry, previews: previews)
                    if selects, let crosshair = state.crosshair {
                        Crosshair().position(geometry.viewPoint(for: crosshair))
                    }
                    if brushes, let pointer {
                        BrushOutline(diameter: geometry.viewLength(state.brushRadius) * 2, erasing: state.erasing)
                            .position(pointer)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .overlay(alignment: .bottomTrailing) { ZoomControls(state: state) }
            .contentShape(Rectangle())
            .gesture(brush(geometry), including: Self.mask(reach.brush))
            .gesture(click(geometry), including: Self.mask(reach.click))
            .pointerStyle(selects ? .rectSelection : nil)
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case let .active(location):
                    pointer = geometry.imagePoint(for: location) == nil ? nil : location
                case .ended:
                    pointer = nil
                }
            }
        }
        .canvasZooming(state, imageSize: growth ?? CGSize(width: source.width, height: source.height),
                       image: ObjectIdentifier(source))
        .focusable()
        .focusEffectDisabled()
        .focused(focus, equals: .canvas)
        .onKeyPress(characters: CharacterSet(charactersIn: "[]eEsS"), phases: .down) { press in
            handle(press) ? .handled : .ignored
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return], phases: .down) { press in
            crosshairKey(press) ? .handled : .ignored
        }
        .onChange(of: state.selectAnnouncement) { _, text in
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
        .task(id: ObjectIdentifier(source)) {
            // A newly opened image takes focus, but not from a text field the user is typing in.
            if focus.wrappedValue == nil { focus.wrappedValue = .canvas }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.sourceName.isEmpty ? "Image to edit" : "Image to edit: \(state.sourceName)")
        .accessibilityValue(maskDescription)
        .accessibilityAddTraits(.isImage)
        .accessibilityHint(masks ? "S switches between Brush and Select. With Brush: E erases, left and right bracket "
            + "change the size. With Select: arrow keys move a crosshair, Return selects there. Command-Z undoes." : "")
        .accessibilityAction(named: "Select subject") { state.selectSubject() }
    }

    /// The saved mask and the stroke being drawn.
    private var shownLayers: [MaskLayer] {
        guard !points.isEmpty else { return state.maskLayers }
        return state.maskLayers + [.stroke(BrushStroke(points: points, radius: state.brushRadius, erases: state.erasing))]
    }

    private var maskDescription: String {
        guard state.editTask != .instruct else { return "Edit by instruction changes the whole image" }
        guard state.editTask != .extend else { return growth.map(StudioState.extendGrowthLabel) ?? "No layout fits this image" }
        guard state.editTask != .upscale else { return state.upscaleNote ?? "This image is too large to upscale" }
        if selects { return state.selectCanvasValue }
        switch state.strokes.count {
        case 0: return "Nothing brushed yet"
        case 1: return "1 brush stroke"
        case let count: return "\(count) brush strokes"
        }
    }

    /// The typed characters are already resolved by the keyboard layout (Swedish types ] as ⌥9), so they decide.
    private func handle(_ press: KeyPress) -> Bool {
        var modifiers: EditKeyModifiers = []
        if press.modifiers.contains(.command) { modifiers.insert(.command) }
        if press.modifiers.contains(.control) { modifiers.insert(.control) }
        if press.modifiers.contains(.option) { modifiers.insert(.option) }
        if press.modifiers.contains(.shift) { modifiers.insert(.shift) }
        guard let key = EditKey(characters: press.characters, modifiers: modifiers),
              let action = EditKeys.action(for: key, fieldFocused: false, mode: state.mode, editTask: state.editTask,
                                           isRunning: state.isRunning) else { return false }
        state.perform(action)
        return true
    }

    /// Arrows show and move the Select tool's crosshair (Shift: farther); Return clicks there (Shift adds, Option takes
    /// away).
    private func crosshairKey(_ press: KeyPress) -> Bool {
        guard selects, state.canSelect || state.crosshair != nil else { return false }
        let large = press.modifiers.contains(.shift)
        switch press.key {
        case .upArrow: state.moveCrosshair(across: 0, down: -1, large: large)
        case .downArrow: state.moveCrosshair(across: 0, down: 1, large: large)
        case .leftArrow: state.moveCrosshair(across: -1, down: 0, large: large)
        case .rightArrow: state.moveCrosshair(across: 1, down: 0, large: large)
        case .return:
            guard !press.modifiers.contains(.command) else { return false }
            state.selectAtCrosshair(mode: Self.mode(shift: large, option: press.modifiers.contains(.option)))
        default: return false
        }
        return true
    }

    private static func mode(shift: Bool, option: Bool) -> SelectMode {
        option ? .subtract : shift ? .add : .replace
    }

    /// A click on the image with the Select tool; Shift and Option are read from the event.
    private func click(_ geometry: CanvasGeometry) -> some Gesture {
        SpatialTapGesture(coordinateSpace: .local)
            .onEnded { tap in
                guard let point = geometry.imagePoint(for: tap.location) else { return }
                focus.wrappedValue = .canvas
                let flags = NSEvent.modifierFlags
                state.select(at: point, mode: Self.mode(shift: flags.contains(.shift), option: flags.contains(.option)))
            }
    }

    /// A drag that starts on the image paints one stroke; points that wander off the image are held at its edge.
    private func brush(_ geometry: CanvasGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { drag in
                pointer = geometry.imagePoint(for: drag.location) == nil ? nil : drag.location
                guard !ignoringDrag else { return }
                if points.isEmpty {
                    guard let start = geometry.imagePoint(for: drag.location) else {
                        ignoringDrag = true
                        return
                    }
                    points = [start]
                    focus.wrappedValue = .canvas // leave the text field, so the brush keys work
                } else {
                    let next = geometry.clampedImagePoint(for: drag.location)
                    // Skip moves of under a pixel; they add nothing to the mask.
                    if let last = points.last, hypot(next.x - last.x, next.y - last.y) >= 1 { points.append(next) }
                }
            }
            .onEnded { _ in
                if !points.isEmpty {
                    state.addStroke(BrushStroke(points: points, radius: state.brushRadius, erases: state.erasing))
                }
                points = []
                ignoringDrag = false
            }
    }
}

/// Where the image sits in its grown canvas (`ExtendGeometry.originalRect`, in final pixels), and both fitted to the view.
private enum ExtendPreview {
    static func frames(final: CGSize, original: CGRect, viewSize: CGSize,
                       zoom: CanvasZoom) -> (canvas: CGRect, image: CGRect) {
        let fit = CanvasGeometry(imageSize: final, viewSize: viewSize, zoom: zoom)
        let canvas = fit.imageFrame
        let scale = canvas.width / max(final.width, 1)
        let image = CGRect(x: canvas.minX + original.minX * scale, y: canvas.minY + original.minY * scale,
                           width: original.width * scale, height: original.height * scale)
        return (canvas, image)
    }
}

/// The grown canvas: the new area hatched, a dashed outline around it. Fixed white and black (not theme tokens), as the
/// brush outline, so it shows over the backdrop in both themes.
private struct ExtendOutline: View {
    let canvas: CGRect
    let image: CGRect

    var body: some View {
        Canvas { context, _ in
            var area = Path(canvas)
            area.addRect(image)
            context.clip(to: area, style: FillStyle(eoFill: true))
            var hatch = Path()
            for start in stride(from: canvas.minX - canvas.height, to: canvas.maxX, by: 10) {
                hatch.move(to: CGPoint(x: start, y: canvas.maxY))
                hatch.addLine(to: CGPoint(x: start + canvas.height, y: canvas.minY))
            }
            context.fill(Path(canvas), with: .color(.black.opacity(0.25)))
            context.stroke(hatch, with: .color(.white.opacity(0.22)), lineWidth: 1)
        }
        .overlay {
            Rectangle()
                .strokeBorder(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .background(Rectangle().strokeBorder(Color.black.opacity(0.4), lineWidth: 3))
                .frame(width: canvas.width, height: canvas.height)
                .position(x: canvas.midX, y: canvas.midY)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The mask in view coordinates, layer by layer in order: painting strokes and regions in the accent colour, erasing
/// ones cut out of what came before, all at once made translucent so the image shows through.
private struct MaskOverlay: View {
    let layers: [MaskLayer]
    let geometry: CanvasGeometry
    let previews: RegionPreviews

    var body: some View {
        Canvas { context, _ in
            context.clip(to: Path(geometry.imageFrame))
            // The accent token at a fixed opacity; the outline below uses fixed white and black, not theme tokens, so
            // it stays visible over any photo (Låda Glass has no photo-overlay token).
            let colour = LadaGlass.accent.color
            for layer in layers {
                guard case let .stroke(stroke) = layer else {
                    if case let .region(region, erases) = layer { draw(region, erases: erases, colour: colour, in: &context) }
                    continue
                }
                let points = stroke.points.map(geometry.viewPoint(for:))
                let width = geometry.viewLength(stroke.radius) * 2
                context.blendMode = stroke.erases ? .clear : .normal
                if points.count == 1, let point = points.first {
                    let dot = CGRect(x: point.x - width / 2, y: point.y - width / 2, width: width, height: width)
                    context.fill(Path(ellipseIn: dot), with: .color(colour))
                } else {
                    var path = Path()
                    path.addLines(points)
                    context.stroke(path, with: .color(colour),
                                   style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .compositingGroup()
        .opacity(0.45)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A region's preview (white where selected) tinted with the accent, or cutting out what is below it.
    private func draw(_ region: RegionMask, erases: Bool, colour: Color, in context: inout GraphicsContext) {
        let image = Image(decorative: previews.image(for: region, dilated: !erases), scale: 1)
        let frame = geometry.imageFrame
        context.blendMode = erases ? .destinationOut : .normal
        context.drawLayer { layer in
            if !erases { layer.addFilter(.colorMultiply(colour)) }
            layer.draw(image, in: frame)
        }
    }
}

/// The brush's size and position under the pointer.
private struct BrushOutline: View {
    let diameter: CGFloat
    let erasing: Bool

    var body: some View {
        Circle()
            .strokeBorder(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: erasing ? [4, 3] : []))
            .background(Circle().strokeBorder(Color.black.opacity(0.5), lineWidth: 3))
            .frame(width: max(diameter, 4), height: max(diameter, 4))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Region previews by region (few at a time), so redraws reuse them; the newest 16 kept.
final class RegionPreviews: @unchecked Sendable {
    private let lock = NSLock()
    private struct Kept {
        let region: RegionMask
        let dilated: Bool
        let image: CGImage
    }

    private var kept: [Kept] = []

    func image(for region: RegionMask, dilated: Bool) -> CGImage {
        if let hit = lock.withLock({ kept.first { $0.dilated == dilated && $0.region == region } }) { return hit.image }
        let image = region.preview(dilated: dilated)
        lock.withLock {
            kept.append(Kept(region: region, dilated: dilated, image: image))
            if kept.count > 16 { kept.removeFirst() }
        }
        return image
    }
}

/// The Select tool's keyboard crosshair: a ring with a cross, white over black like the brush outline.
private struct Crosshair: View {
    var body: some View {
        ZStack {
            Circle().strokeBorder(Color.black.opacity(0.5), lineWidth: 3)
            Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5)
            Path { path in
                path.move(to: CGPoint(x: 12, y: 2))
                path.addLine(to: CGPoint(x: 12, y: 22))
                path.move(to: CGPoint(x: 2, y: 12))
                path.addLine(to: CGPoint(x: 22, y: 12))
            }
            .stroke(Color.white.opacity(0.9), lineWidth: 1)
        }
        .frame(width: 24, height: 24)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
