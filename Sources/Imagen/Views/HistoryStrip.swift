import ImageIO
import ImagenCore
import SwiftUI

/// Thumbnails of finished images, newest first; choosing one shows it on the canvas.
struct HistoryStrip: View {
    let items: [HistoryItem]
    let select: (HistoryItem) -> Void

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
                            .accessibilityLabel(item.prompt.isEmpty ? "Image" : item.prompt)
                            .help(item.prompt)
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
                image = await Task.detached(priority: .utility) { Self.thumbnail(of: url) }.value
            }
    }

    private nonisolated static func thumbnail(of url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 192,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
