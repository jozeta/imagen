import AppKit
import Observation
import SwiftUI

/// What the Edit menu's Undo and Redo items need from AppKit, kept current so SwiftUI re-validates them: whether the
/// studio window is key, whether a text field has focus, and what the focused responder's undo manager can do.
/// Refreshed after every window update (focus moves, typing, undo and redo all end in one).
@MainActor @Observable
final class UndoStatus {
    private(set) var inStudioWindow = false
    private(set) var fieldFocused = false
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// The studio's window, found by `WindowReader`.
    @ObservationIgnored weak var studioWindow: NSWindow?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let key = NSApp.keyWindow
        let responder = key?.firstResponder
        update(\.inStudioWindow, to: key != nil && key === studioWindow)
        update(\.fieldFocused, to: responder is NSText) // a text field edits through AppKit's field editor
        update(\.canUndo, to: responder?.undoManager?.canUndo ?? false)
        update(\.canRedo, to: responder?.undoManager?.canRedo ?? false)
    }

    /// Assigns only real changes, so the menus aren't rebuilt after every event.
    private func update(_ property: ReferenceWritableKeyPath<UndoStatus, Bool>, to value: Bool) {
        if self[keyPath: property] != value { self[keyPath: property] = value }
    }
}

/// Hands the window it is placed in to `found`.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        ReaderView(found: found)
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ReaderView: NSView {
        let found: (NSWindow?) -> Void

        init(found: @escaping (NSWindow?) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            found(window)
        }
    }
}
