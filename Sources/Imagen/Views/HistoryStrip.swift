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
    /// Takes the item out of the history; `true` also moves its image to the Trash.
    let remove: (HistoryItem, Bool) -> Void
    /// A job is running: nothing can be removed until it ends.
    let isRunning: Bool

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
                            .contextMenu { menu(for: item) }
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

    /// The thumbnail's context menu, in the usual Mac order: what to do with it in imagen, copy and share, open or find
    /// the file, then take it away.
    @ViewBuilder private func menu(for item: HistoryItem) -> some View {
        Button("Edit this") { edit(item) }
        if item.task == .create {
            Button("Use again") { useAgain(item) }
        }
        Divider()
        // history.json is untrusted: copy, share and open act only on a plain PNG file.
        let image = item.plainImageFile
        Button("Copy Image") { if let image { HistoryActions.copyImage(image) } }
            .disabled(image == nil)
        if !item.prompt.isEmpty {
            Button("Copy Prompt") { HistoryActions.copyText(item.prompt) }
        }
        if let image {
            ShareLink("Share…", item: image)
        }
        Divider()
        Button("Open") { if let image { NSWorkspace.shared.open(image) } }
            .disabled(image == nil)
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.file]) }
            .disabled(!item.file.isFileURL)
        Divider()
        Button("Remove from History") { remove(item, false) }
            .disabled(isRunning)
        Button("Move to Trash") { remove(item, true) }
            .disabled(isRunning)
    }
}

/// The pasteboard side of the history's menu.
enum HistoryActions {
    /// One pasteboard item with the file's PNG bytes (read off the main thread, not decoded, at most
    /// `ImageLoader.defaultMaxBytes`) and the file itself, so it pastes once into image editors and into Finder.
    static func copyImage(_ file: URL) {
        Task.detached(priority: .userInitiated) {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
            let data = size <= ImageLoader.defaultMaxBytes ? try? Data(contentsOf: file) : nil
            await MainActor.run {
                let item = NSPasteboardItem()
                if let data { item.setData(data, forType: .png) }
                item.setString(file.absoluteString, forType: .fileURL)
                let board = NSPasteboard.general
                board.clearContents()
                board.writeObjects([item])
            }
        }
    }

    static func copyText(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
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
