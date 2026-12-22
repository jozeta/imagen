import AppKit
import ImagenCore
import SwiftUI

/// Thumbnails of finished images, newest first; choosing one shows it on the canvas, and its context menu (or the
/// accessibility actions) opens it in Edit or uses its settings again (style, size, prompt and reference images).
struct HistoryStrip: View {
    let items: [HistoryItem]
    let select: (HistoryItem) -> Void
    let edit: (HistoryItem) -> Void
    let useAgain: (HistoryItem) -> Void

    private let columns = [GridItem(.adaptive(minimum: 56, maximum: 96), spacing: LadaGlass.Spacing.xs)]

    var body: some View {
        if items.isEmpty {
            Text("Images you make appear here.")
                .font(LadaGlass.Typography.body)
                .foregroundStyle(LadaGlass.Colors.muted)
        } else {
            ScrollView(.vertical) {
                LazyVGrid(columns: columns, spacing: LadaGlass.Spacing.xs) {
                    ForEach(items) { item in
                        Button { select(item) } label: { Thumbnail(url: item.file) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(StudioState.historyLabel(item))
                            .help(item.prompt.isEmpty && ![.extend, .upscale].contains(item.task) ? ""
                                  : StudioState.historyLabel(item))
                            .contextMenu {
                                if item.task == .create {
                                    Button("Use again") { useAgain(item) }
                                }
                                Button("Edit this") { edit(item) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.file]) }
                            }
                            .accessibilityAction(named: "Edit this") { edit(item) }
                            .accessibilityActions {
                                if item.task == .create {
                                    Button("Use again") { useAgain(item) }
                                }
                            }
                    }
                }
            }
            .scrollIndicators(.automatic)
        }
    }
}

/// A small square preview, decoded off the main thread at thumbnail size.
private struct Thumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        RoundedRectangle(cornerRadius: LadaGlass.Radius.small, style: .continuous)
            .fill(LadaGlass.Colors.surface)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: LadaGlass.Radius.small, style: .continuous))
            .task(id: url) {
                let url = url
                let thumbnail = await Task.detached(priority: .utility) { Self.thumbnail(of: url) }.value
                // A newer URL's decode has started: this older one must not overwrite it.
                guard !Task.isCancelled else { return }
                image = thumbnail
            }
    }

    /// Under the same file checks and limits as opening an image: a history file may have been replaced since.
    private nonisolated static func thumbnail(of url: URL) -> CGImage? {
        ImageLoader.thumbnail(url, maxPixelSize: 192)
    }
}
