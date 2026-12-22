import AppKit
import ImagenCore
import SwiftUI

/// Zoom and pan for a canvas that shows an image: a trackpad pinch zooms about the fingers, two-finger scrolling (or a
/// mouse wheel) pans a zoomed image, ⌘-scroll zooms about the pointer, and the canvas reports its sizes to the studio
/// so the View menu's ⌘+ / ⌘− / ⌘0 act on it. The zoom itself is `StudioState.zoom`.
struct CanvasZooming: ViewModifier {
    let state: StudioState
    /// The image's size in pixels (for Extend, the size it grows to).
    let imageSize: CGSize
    /// Tells one image from another, so a different image of the same size starts fitted.
    let image: AnyHashable

    /// This canvas's token: a canvas that leaves after another laid out doesn't clear the other's zoom.
    @State private var token = UUID()
    /// The window the canvas is in: scrolls in other windows (Settings, an alert) are never taken.
    @State private var window = WindowBox()

    /// The previous magnification of the pinch in progress, so each change zooms by the step since the last one.
    @State private var lastMagnification: CGFloat = 1
    /// The pointer over the canvas, in its own points: the anchor for ⌘-scroll.
    @State private var pointer: CGPoint?
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .clipped()
            .background(WindowReader { [window] in window.window = $0 })
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                state.canvasLaidOut(imageSize: imageSize, viewSize: size, image: image, canvas: token)
            }
            .onChange(of: imageSize) { _, size in
                state.canvasLaidOut(imageSize: size, viewSize: state.zoomViewSize ?? .zero, image: image, canvas: token)
            }
            .onChange(of: image) { _, image in
                state.canvasLaidOut(imageSize: imageSize, viewSize: state.zoomViewSize ?? .zero, image: image,
                                    canvas: token)
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case let .active(location): pointer = location
                case .ended: pointer = nil
                }
            }
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        state.pinch(by: value.magnification / lastMagnification, around: value.startLocation)
                        lastMagnification = value.magnification
                    }
                    .onEnded { _ in lastMagnification = 1 }
            )
            .onAppear { installScrollMonitor() }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
                state.canvasGone(token)
            }
    }

    /// Scroll events go to the window under the pointer; only those over this canvas are taken.
    private func installScrollMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { handle(event) } ? nil : event
        }
    }

    @MainActor private func handle(_ event: NSEvent) -> Bool {
        // Only a scroll in the canvas's own window, with that window under the pointer (not covered by Settings).
        guard let pointer, let canvasWindow = window.window, event.window === canvasWindow,
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
                == canvasWindow.windowNumber else { return false }
        // A mouse wheel moves in lines; a trackpad in points.
        let perUnit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        let across = event.scrollingDeltaX * perUnit, down = event.scrollingDeltaY * perUnit
        if event.modifierFlags.contains(.command) {
            guard down != 0 else { return true }
            state.pinch(by: exp(down * 0.01), around: pointer)
            return true
        }
        // A fitted image has nothing to pan to: let the scroll go elsewhere.
        guard !state.zoom.isFit else { return false }
        state.pan(by: CGSize(width: across, height: down))
        return true
    }
}

extension View {
    func canvasZooming(_ state: StudioState, imageSize: CGSize, image: AnyHashable) -> some View {
        modifier(CanvasZooming(state: state, imageSize: imageSize, image: image))
    }
}

/// Holds the window a view is in (a reference, so reading it never redraws).
final class WindowBox {
    weak var window: NSWindow?
}

/// Zoom out, the zoom in percent (a click fits), zoom in: small glass buttons in the canvas's corner.
struct ZoomControls: View {
    let state: StudioState

    var body: some View {
        HStack(spacing: LadaGlass.Spacing.xs) {
            Button { state.zoomOut() } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(state.zoom.isFit)
                .help("Zoom out (Command-Minus)")
                .accessibilityLabel("Zoom out")
            Button { state.zoomToFit() } label: {
                Text(state.zoomPercent.map { "\($0) %" } ?? "Fit")
                    .monospacedDigit()
                    .frame(minWidth: 48)
            }
            .help("Zoom to fit (Command-0)")
            .accessibilityLabel("Zoom to fit")
            .accessibilityValue(state.zoomPercent.map { "\($0) percent" } ?? "")
            Button { state.zoomIn() } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(state.zoom.scale >= CanvasZoom.maximum)
                .help("Zoom in (Command-Plus)")
                .accessibilityLabel("Zoom in")
        }
        .buttonStyle(.lg(.ghost))
        .controlSize(.small)
        .padding(LadaGlass.Spacing.xs)
        .lgSurface(cornerRadius: LadaGlass.Radius.control)
        .padding(LadaGlass.Spacing.s)
    }
}
