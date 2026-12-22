import Foundation

/// The history: loading it, showing an item, and the strip's menu (Remove from History, Move to Trash).
public extension StudioState {
    func refreshHistory() async {
        history = await loadHistory()
    }

    /// Shows a finished image from the history on the canvas (in Create mode), with its description and style.
    func show(_ item: HistoryItem) {
        guard !isRunning else { return }
        revealed.insert(item.id)
        mode = .create
        // A Generate Image item's description and style come back in the field (an edit's text isn't one).
        if item.task == .create, !isImproving { restoreDescription(of: item) }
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

    /// Takes a history item out of the strip and then, with `trash`, moves its image to the Trash (only a plain PNG
    /// file, `HistoryItem.isPlainImageFile`: history.json is untrusted; one already gone is fine). The entry goes first,
    /// so a failed trash leaves the file where it was and never a listed item without its image. An image shown from it
    /// leaves the canvas. Nothing changes while a job runs (it adds to the history when it ends).
    func removeFromHistory(_ item: HistoryItem, trash: Bool) async {
        guard !isRunning else { return }
        do {
            try await removeHistory(item.id)
        } catch {
            phase = .failed(Self.historyRemoveFailedMessage)
            return
        }
        history = await loadHistory()
        if editResult == item.file { editResult = nil }
        if phase == .done(item.file) { phase = .idle }
        guard trash, !HistoryItem.isGone(item.file) else { return }
        do {
            guard let file = item.plainImageFile else { throw CocoaError(.fileWriteUnknown) }
            try trashFile(file)
        } catch where (error as? CocoaError)?.code == .fileNoSuchFile {
            // Gone meanwhile.
        } catch {
            // A job started while the entry was removed keeps its progress on screen.
            if !isRunning { phase = .failed(Self.trashFailedMessage(item.file)) }
        }
    }
}
