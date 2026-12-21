import AppKit
import ImagenCore
import SwiftUI

/// The one window: the sidebar (mode, profile, size, history) beside the canvas and the prompt bar.
struct StudioView: View {
    @Bindable var state: StudioState
    let catalog: ModelCatalog
    let store: ModelStore

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(state: state)
                .frame(width: 232)
            Rectangle()
                .fill(LadaGlass.Colors.border)
                .frame(width: 1)
                .accessibilityHidden(true)
            VStack(spacing: LadaGlass.Spacing.m) {
                CanvasView(state: state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if state.mode == .create {
                    PromptBar(state: state)
                }
            }
            .padding(LadaGlass.Spacing.l)
        }
        .lgBackdrop()
        .lgCompact()
        .preferredColorScheme(.dark)
        .sheet(item: consent) { variant in
            DownloadConsentSheet(variant: variant, bytes: bytesToDownload(variant)) { state.answerConsent($0) }
        }
        .task { await state.refreshHistory() }
    }

    /// Closing the sheet any other way than its buttons counts as "Not now".
    private var consent: Binding<ModelVariant?> {
        Binding(get: { state.pendingConsent }, set: { if $0 == nil { state.answerConsent(false) } })
    }

    /// What is still missing: components shared with an installed variant aren't downloaded again.
    private func bytesToDownload(_ variant: ModelVariant) -> Int64 {
        max(0, catalog.downloadSize(of: variant) - store.installedSize(variant, in: catalog))
    }
}

/// The image, the work in progress, or what to do next.
private struct CanvasView: View {
    let state: StudioState

    var body: some View {
        Group {
            if state.mode == .edit {
                LGStateView(.empty, title: "Open an image to edit it",
                            message: "Replace, Remove and Edit by instruction work on an image you open.")
            } else {
                switch state.phase {
                case .idle:
                    LGStateView(.empty, title: "Describe an image to create it",
                                message: "Pick a profile and a size, type a description below and press Create.")
                case let .downloading(fraction):
                    ProgressPanel(title: "Downloading the model", fraction: fraction) { state.cancel() }
                case let .generating(fraction):
                    ProgressPanel(title: "Making the image", fraction: fraction) { state.cancel() }
                case let .failed(message):
                    LGStateView(.error, title: "The image wasn't made", message: message,
                                actionTitle: "Try again") { state.generate() }
                case let .done(url):
                    ResultView(url: url, description: state.shownPrompt)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lgPanel()
    }
}

/// Progress in place, with Cancel (Esc).
private struct ProgressPanel: View {
    let title: String
    let fraction: Double
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: LadaGlass.Spacing.m) {
            Text(title)
                .font(LadaGlass.Typography.subtitle)
                .foregroundStyle(LadaGlass.Colors.text)
            ProgressView(value: min(max(fraction, 0), 1))
                .frame(maxWidth: 320)
                .accessibilityLabel(title)
                .accessibilityValue(StudioState.percentText(fraction))
            Button("Cancel", action: cancel)
                .buttonStyle(.lg(.secondary))
                .keyboardShortcut(.cancelAction)
                .accessibilityHint("Stops making the image")
        }
        .padding(LadaGlass.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The finished image, fitted to the canvas, with a way to find the file.
private struct ResultView: View {
    let url: URL
    let description: String
    @State private var image: CGImage?
    @State private var unreadable = false

    var body: some View {
        VStack(spacing: LadaGlass.Spacing.s) {
            if let image {
                Image(image, scale: 1, label: Text(description.isEmpty ? "Created image" : description))
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: LadaGlass.Radius.small, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .buttonStyle(.lg(.ghost))
            } else if unreadable {
                LGStateView(.error, title: "The image can't be opened",
                            message: "It may have been moved or deleted.")
            } else {
                ProgressView().accessibilityLabel("Opening the image")
            }
        }
        .task(id: url) {
            image = nil
            unreadable = false
            let url = url
            image = await Task.detached(priority: .userInitiated) { try? ImageLoader.load(url) }.value
            unreadable = image == nil
        }
    }
}
