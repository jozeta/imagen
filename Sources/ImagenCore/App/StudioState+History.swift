import Foundation

/// The history: loading it, showing an item, and the strip's menu (Remove from History, Move to Trash).
public extension StudioState {
    func refreshHistory() async {
        history = await loadHistory()
    }

    /// Shows a finished image from the history on the canvas (in Create mode).
    func show(_ item: HistoryItem) {
        guard !isRunning else { return }
        mode = .create
        shownPrompt = item.prompt
        steppedDown = false
        largestSide = nil
        historyNote = nil
        phase = .done(item.file)
    }

    /// Clears a message about the last job or open.
    func dismissMessage() {
        if case .failed = phase { phase = .idle }
    }

    /// Takes a history item out of the strip and, with `trash`, moves its image to the Trash first (a file already gone
    /// is fine; one that can't be trashed keeps the item). An image shown from it leaves the canvas. Nothing changes
    /// while a job runs (it adds to the history when it ends).
    func removeFromHistory(_ item: HistoryItem, trash: Bool) async {
        guard !isRunning else { return }
        if trash {
            do {
                try trashFile(item.file)
            } catch where (error as? CocoaError)?.code == .fileNoSuchFile {
                // Already gone: removing the item is all that's left.
            } catch {
                phase = .failed(Self.trashFailedMessage(item.file))
                return
            }
        }
        do {
            try await removeHistory(item.id)
        } catch {
            phase = .failed(Self.historyRemoveFailedMessage)
            return
        }
        history = await loadHistory()
        if phase == .done(item.file) { phase = .idle }
    }
}
