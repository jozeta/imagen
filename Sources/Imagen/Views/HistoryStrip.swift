import AppKit
import ImagenCore
import SwiftUI

/// Thumbnails of finished images, newest first; choosing one shows it on the canvas (a Generate Image one also puts its
/// description and style back), and its context menu (or the
/// accessibility actions) opens it in Edit or uses its settings again (style, size, prompt and reference images).
struct HistoryStrip: View {
    let items: [HistoryItem]
    let select: (HistoryItem) -> Void
    let edit: (HistoryItem) -> Void
    let useAgain: (HistoryItem) -> Void
    /// Makes a new image from the item's settings with a new seed.
    let moreLikeThis: (HistoryItem) -> Void
    let canMakeMoreLike: (HistoryItem) -> Bool
    /// An Adult image not yet shown this session (Settings → Adult content → Blur Adult thumbnails).
    let isBlurred: (HistoryItem) -> Bool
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
                        Button { select(item) } label: { Thumbnail(url: item.file, blurred: isBlurred(item)) }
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
                                if canMakeMoreLike(item) {
                                    Button("More like this") { moreLikeThis(item) }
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
        if item.task == .create, item.references.isEmpty {
            Button("More like this") { moreLikeThis(item) }
                .disabled(!canMakeMoreLike(item))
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
        Button("Open") {
            // Checked again now: the file may have changed since the menu opened.
            if let image, HistoryItem.isPlainImageFile(image) { NSWorkspace.shared.open(image) }
        }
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
    /// Claims the pasteboard now with one item: the file, and its PNG bytes supplied only when something pastes them
    /// (read then, checked again as a plain image file, at most `ImageLoader.defaultMaxBytes`, never decoded), so it
    /// pastes once into image editors and into Finder, and a later copy is never overwritten.
    static func copyImage(_ file: URL) {
        let item = NSPasteboardItem()
        item.setString(file.absoluteString, forType: .fileURL)
        // One provider per copy, kept until the next copy replaces it: a finished earlier copy can't touch this one.
        let provider = PNGProvider(file: file)
        item.setDataProvider(provider, forTypes: [.png])
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects([item])
        PNGProvider.current = provider // only now: the previous copy's provider lives until its item is gone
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
    /// Blurred with an eye-slash mark until shown (an Adult image).
    var blurred = false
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
                        .blur(radius: blurred ? 14 : 0, opaque: true)
                }
            }
            .overlay {
                if blurred {
                    Image(systemName: "eye.slash")
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .accessibilityHidden(true)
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

/// Supplies one Copy Image's PNG bytes when a paste asks for them. AppKit asks on the main thread; the read is the
/// file's bytes only (no decoding), at most `ImageLoader.defaultMaxBytes`, about a tenth of a second from an internal
/// disk at that size. Reading at copy time instead would have to finish before the pasteboard is claimed, or a later
/// copy could be overwritten.
private final class PNGProvider: NSObject, NSPasteboardItemDataProvider {
    /// The latest copy's provider, kept alive while its item may be pasted.
    static var current: PNGProvider?
    private let file: URL

    init(file: URL) {
        self.file = file
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard file.pathExtension.lowercased() == "png", let data = HistoryItem.readPlainFile(file) else { return }
        item.setData(data, forType: type)
    }
}
