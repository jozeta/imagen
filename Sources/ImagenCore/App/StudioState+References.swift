import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// Generate Image's reference images: added from files (Add images…, or a drop on the prompt bar), removed, reordered,
/// sent with the next Create, and restored from the history by "Use again". Files are untrusted: they open through
/// `loadImage` (`ImageLoader` in the app), off the main actor.
public extension StudioState {
    /// The most reference images one image can use.
    static var maxReferences: Int { ReferenceScaling.maxCount }

    /// The reference strip shows (Generate Image only; edits don't use references).
    var showsReferences: Bool { mode == .create }

    /// Another reference fits.
    var canAddReferences: Bool { !style.isAdult && references.count < Self.maxReferences && !isAddingReferences }

    /// Whether the file's name says it is an image (a drop of anything else is skipped without a message).
    nonisolated static func isImageFile(_ url: URL) -> Bool {
        url.isFileURL && (UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false)
    }

    /// Opens the image files among `urls` as references, after the current ones, up to `maxReferences`. Files that
    /// aren't images are skipped; an image that can't be opened, or one past the limit, is reported in
    /// `referenceMessage`.
    func addReferences(_ urls: [URL]) {
        let files = urls.filter(Self.isImageFile)
        guard !files.isEmpty else { return }
        referenceMessage = nil
        guard references.count < Self.maxReferences else {
            referenceMessage = Self.referenceLimitMessage
            return
        }
        let generation = referenceGeneration
        addingReferences += 1
        let load = loadImage
        Task {
            let results = await Task.detached(priority: .userInitiated) {
                files.map { url in
                    (url.lastPathComponent, Result {
                        (try load(url), ImageExporter.metadata(at: url)[ProvenanceStamp.metadataKey] != nil)
                    })
                }
            }.value
            addingReferences -= 1
            guard generation == referenceGeneration else { return }
            var problem: String?
            for (name, result) in results {
                switch result {
                case let .success((image, stamped)):
                    guard references.count < Self.maxReferences else {
                        problem = problem ?? Self.referenceLimitMessage
                        continue
                    }
                    references.append(ReferenceImage(image: image, name: name, stamped: stamped))
                case let .failure(error):
                    problem = problem ?? "\(name): \(Self.message(for: error as? ImageLoadError ?? .unreadable))"
                }
            }
            referenceMessage = problem
        }
    }

    func removeReference(_ id: UUID) {
        references.removeAll { $0.id == id }
        referenceMessage = nil
    }

    /// Moves the reference `offset` places (⌥← is -1, ⌥→ is 1), held within the list.
    func moveReference(_ id: UUID, by offset: Int) {
        guard let from = references.firstIndex(where: { $0.id == id }) else { return }
        let destination = min(max(from + offset, 0), references.count - 1)
        guard destination != from else { return }
        references.insert(references.remove(at: from), at: destination)
    }

    /// Moves the reference in front of `target` (a drag onto another thumbnail); nil moves it to the end.
    func moveReference(_ id: UUID, before target: UUID?) {
        guard id != target, let from = references.firstIndex(where: { $0.id == id }) else { return }
        let moved = references.remove(at: from)
        let destination = target.flatMap { target in references.firstIndex { $0.id == target } } ?? references.endIndex
        references.insert(moved, at: destination)
    }

    /// Puts a history item's settings back in Generate Image: its style, shape, prompt (with the user's own text for
    /// ⌘Z when it was improved) and its reference copies, which open through `loadImage` like any file. Only for images
    /// Generate Image made (an edit's settings need its source image), and not while a job runs.
    func useAgain(_ item: HistoryItem) {
        guard !isImproving, !isRunning, item.task == .create else { return }
        mode = .create
        restoreDescription(of: item)
        aspect = item.width > item.height ? .landscape : item.width < item.height ? .portrait : .square
        referenceGeneration += 1
        references = []
        let urls = item.references.prefix(Self.maxReferences).compactMap(referenceURL)
        let missing = item.references.count - urls.count
        guard !urls.isEmpty || missing > 0 else { return }
        let generation = referenceGeneration
        addingReferences += 1
        let load = loadImage
        let stamped = item.referencesStamped
        Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                urls.map { url in
                    (try? load(url)).map { ReferenceImage(image: $0, name: url.lastPathComponent, stamped: stamped) }
                }
            }.value
            addingReferences -= 1
            guard generation == referenceGeneration else { return }
            references = loaded.compactMap { $0 }
            if loaded.contains(where: { $0 == nil }) || missing > 0 {
                referenceMessage = "Some of this image's reference images are no longer there."
            }
        }
    }

    /// Puts a Generate Image item's description (with ⌘Z to the user's own text when it was improved) and style back;
    /// an Adult style with Adult content off becomes the default style, with a note.
    func restoreDescription(of item: HistoryItem) {
        style = allowed(item.style)
        prompt = item.prompt
        improvement = item.originalPrompt.flatMap { $0 == item.prompt ? nil : Improvement(original: $0, improved: item.prompt) }
        referenceMessage = item.style == style ? nil : Self.adultStylesOffNote
    }

    /// The message when more images are added than fit.
    static var referenceLimitMessage: String { "Use up to \(maxReferences) images. Remove one to add another." }
}
