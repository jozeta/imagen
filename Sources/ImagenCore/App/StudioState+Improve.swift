import Foundation
import os

/// ✨ Improve prompt: rewrites the description in place, streaming the text in. Stop (Esc) or a failure puts the
/// user's text back; ⌘Z after an improvement does too (one level). It counts as a job (`onJobStart`), and no Create or
/// edit starts while it runs, nor it while one runs or a click does; it cancels a warm-up.
public extension StudioState {
    var canImprove: Bool {
        mode == .create && improveRun != nil && !isRunning && !isImproving && !isSelecting && !isAddingReferences
            && isAvailable(.improve)
            && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The prompt is the last improvement, untouched since (any change drops it): ⌘Z puts the user's own text back.
    var canUndoImprove: Bool { improvement != nil && !isImproving }

    /// Starts rewriting the prompt for the current style (and references); does nothing if `canImprove` is false.
    func improve() {
        guard canImprove, let run = improveRun else { return }
        cancelWarmUp()
        let original = prompt
        let id = UUID()
        let stop = OSAllocatedUnfairLock(initialState: false)
        improveID = id
        improveOriginal = original
        improveStop = stop
        improvement = nil
        improveMessage = nil
        isImproving = true
        onJobStart?()
        // Adult styles make images from text only: their Improve sends no references either.
        let (style, images) = (style, style.isAdult ? [] : references.map(\.image))
        // Each text is the whole answer so far, so only the newest matters.
        let (stream, texts) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
        improveTask = Task {
            let consumer = Task { for await text in stream { self.showStreamed(text, of: id) } }
            let result: Result<String, Error>
            do {
                result = .success(try await run(original, style, images) { text in
                    texts.yield(text)
                    return !stop.withLock { $0 }
                })
            } catch {
                result = .failure(error)
            }
            texts.finish()
            await consumer.value
            self.finishImprove(result, of: id)
        }
    }

    /// Stops Improve and puts the user's text back at once.
    func cancelImprove() {
        guard isImproving else { return }
        improveStop?.withLock { $0 = true }
        improveTask?.cancel()
        endImprove()
        prompt = improveOriginal
    }

    /// ⌘Z after an improvement: the user's own text again (one level).
    func undoImprove() {
        guard canUndoImprove, let improvement else { return }
        prompt = improvement.original
        self.improvement = nil
    }

    private func showStreamed(_ text: String, of id: UUID) {
        guard id == improveID else { return }
        // A character split across two streamed batches shows as U+FFFD until the final text arrives.
        prompt = text.replacingOccurrences(of: "\u{FFFD}", with: "")
    }

    private func finishImprove(_ result: Result<String, Error>, of id: UUID) {
        guard id == improveID else { return }
        let original = improveOriginal
        endImprove()
        switch result {
        case let .success(text):
            prompt = text
            improvement = text == original ? nil : Improvement(original: original, improved: text)
        case .failure(JobError.cancelled), .failure(is CancellationError):
            prompt = original
        case let .failure(error):
            // A refusal can come after text streamed: none of it is kept.
            prompt = original
            improveMessage = Self.improveMessage(for: error as? JobError ?? .engine(""))
        }
    }

    /// Why Improve didn't change the prompt: a job's message, except that nothing was being made.
    static func improveMessage(for error: JobError) -> String {
        switch error {
        case .engine, .composite, .save: return "The prompt couldn't be improved. Try again."
        default: return message(for: error)
        }
    }

    private func endImprove() {
        improveID = nil
        improveTask = nil
        improveStop = nil
        isImproving = false
    }
}
