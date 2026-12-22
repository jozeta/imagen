import CoreGraphics
import Foundation

extension StudioState {
    // MARK: - Opening

    /// Opens an image file to edit (from the Open panel, a drop, Finder or the command line) and switches to Edit.
    /// Loading happens off the main actor; failures show as the phase's message and keep the current image.
    /// While a job runs the file waits, and the newest one asked for opens when the job ends.
    public func open(_ url: URL) {
        open(url, claimed: false)
    }

    /// `claimed`: the file is Uncensored work by the history's record; it counts as claiming a stamp even without one.
    func open(_ url: URL, claimed: Bool) {
        guard !isRunning else {
            pendingOpen = (url, claimed)
            return
        }
        mode = .edit
        dismissMessage()
        let id = UUID()
        openID = id
        isOpening = true
        Task {
            let load = self.loadImage
            let result = await Task.detached(priority: .userInitiated) {
                Result { (try load(url), ProvenanceStamp.claim(in: ImageExporter.metadata(at: url))) }
            }.value
            guard id == self.openID else { return }
            self.openID = nil
            self.isOpening = false
            // A job started meanwhile (Create, from the other mode) owns the phase and the result.
            let jobRunning = self.isRunning
            switch result {
            case let .success((image, stamp)):
                self.source = image
                self.sourceName = url.lastPathComponent
                self.sourceStamp = stamp ?? (claimed ? "" : nil)
                self.maskLayers = []
                self.imageOpened()
                self.updateExtendLayout(keepingChoice: false)
                self.updateUpscaleFactor()
                if !jobRunning {
                    self.editResult = nil
                    self.phase = .idle
                }
            case let .failure(error):
                if !jobRunning { self.phase = .failed(Self.message(for: error as? ImageLoadError ?? .unreadable)) }
            }
        }
    }

    /// Opens a finished image from the history to edit it.
    public func edit(_ item: HistoryItem) {
        open(item.file, claimed: item.style.isAdult || item.provenanceClaimed)
    }

    /// Makes the finished edit the image to edit next, with a fresh mask.
    public func useResultAsSource() {
        guard let editResult else { return }
        open(editResult)
    }

    /// Goes back from the finished edit to the image and mask it was made from (the result stays saved).
    public func discardEditResult() {
        editResult = nil
        if case .done = phase { phase = .idle }
    }
}
