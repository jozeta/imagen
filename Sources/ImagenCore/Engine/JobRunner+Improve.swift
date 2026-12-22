import CoreGraphics
import Foundation
import os

/// ✨ Improve prompt. Kept out of `JobRunner.swift` for its length; the members it shares with `run` (`store`,
/// `engine`, `choosePlan`, `anyFace`, `requireAllowed`, `offActor`, `message`) are internal for this file only.
extension JobRunner {
    /// ✨ Improve prompt: rewrites `prompt` for `style` with the text encoder of the model Create would use among the
    /// installed ones (with `references`, Create with references; the memory guard may pick a smaller one), streaming the
    /// cleaned text so far to `onText`; a false from `onText`, or cancelling the calling Task, throws
    /// `JobError.cancelled`. The content limits are checked on the
    /// user's text before anything loads and on the answer before it is returned (`JobError.contentRefused`, with
    /// faces looked for in `references`); the answer already streamed must then not be kept. An empty answer returns
    /// the user's text. Nothing is saved. Every failure is a `JobError`.
    public func improve(prompt: String, style: Style, references: [CGImage] = [],
                        onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        do {
            return try await performImprove(prompt: prompt, style: style, references: references, onText: onText)
        } catch let error as JobError {
            throw error
        } catch is CancellationError {
            throw JobError.cancelled
        } catch let error as PromptError {
            throw JobError.prompt(error)
        } catch SelectionError.notInstalled {
            throw JobError.modelMissing
        } catch let error as SelectionError {
            throw JobError.selection(error)
        } catch {
            throw JobError.engine(Self.message(error))
        }
    }

    private func performImprove(prompt: String, style: Style, references: [CGImage],
                                onText: @escaping @Sendable (String) -> Bool) async throws -> String {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw PromptError.empty }
        guard text.count <= ProfilePreset.maxPromptLength else {
            throw PromptError.tooLong(max: ProfilePreset.maxPromptLength)
        }
        let references = style.isAdult ? [] : references
        let scaled = try await Self.offActor { references.prefix(ReferenceScaling.maxCount).map { ReferenceScaling.scaled($0) } }
        let hasFace = await anyFace(in: scaled)
        // An Adult style's look is sexual on its own (`ContentLimits.check`'s `sexualContext`).
        let adult = style.isAdult
        try Self.requireAllowed(text, hasFace: hasFace, sexualContext: adult)
        // The model Generate Image would use: reference work when references come with the text.
        // FLUX's encoder rewrites for every style: an Adult style (Z-Image, which has none) asks as the default style.
        let plan = try await choosePlan(style: style.isAdult ? .defaultStyle : style, task: .create, kind: .improve,
                                        improving: scaled.isEmpty ? .create : .reference, events: { _ in })
        let request = ImproveRequest(variant: plan.variant, modelDirectory: store.root,
                                     systemPrompt: PromptImprovement.systemPrompt(for: style), prompt: text,
                                     maxTokens: PromptImprovement.maxTokens, seed: UInt64.random(in: .min ... .max))
        let refusal = OSAllocatedUnfairLock<ContentLimits.Reason?>(initialState: nil)
        let checked = Self.checkedStream(hasFace: hasFace, sexualContext: adult, refusal: refusal, onText: onText)
        let improved: String
        do {
            improved = try await engine.improve(request, onText: checked)
        } catch {
            if let reason = refusal.withLock({ $0 }) { throw JobError.contentRefused(reason) }
            if error is CancellationError || Task.isCancelled { throw JobError.cancelled }
            if (error as? EngineFailure)?.isModelMissing == true { throw JobError.modelMissing }
            throw JobError.engine(Self.message(error))
        }
        if let reason = refusal.withLock({ $0 }) { throw JobError.contentRefused(reason) }
        let answer = PromptImprovement.cleaned(improved)
        guard !answer.isEmpty else { return text }
        try Self.requireAllowed(answer, hasFace: hasFace, sexualContext: adult)
        return answer
    }

    /// Every partial answer is checked before it is shown: the first refused one stops the encoder and is dropped,
    /// and its reason goes in `refusal`.
    private static func checkedStream(hasFace: Bool, sexualContext: Bool, refusal: OSAllocatedUnfairLock<ContentLimits.Reason?>,
                                      onText: @escaping @Sendable (String) -> Bool) -> @Sendable (String) -> Bool {
        { partial in
            // Once refused, nothing more is shown, even from an encoder that keeps streaming after a false.
            if refusal.withLock({ $0 }) != nil { return false }
            // A last word with nothing after it may be unfinished ("sed" of "sedan"): it is neither judged nor shown
            // until the next chunk. The final answer is judged whole.
            let finished = ContentLimits.withoutUnfinishedWord(partial)
            if case let .refused(reason) = ContentLimits.check(prompt: finished, referencesHaveFace: hasFace,
                                                                   sexualContext: sexualContext) {
                // A number and year word at the very end ("carved 12 years") may yet be "12 years ago": show the text
                // before them if that passes, and judge them with the next words.
                let held = ContentLimits.withoutTrailingAgeWords(finished)
                if held != finished, ContentLimits.check(prompt: held, referencesHaveFace: hasFace,
                                                                       sexualContext: sexualContext) == .allowed {
                    return onText(held)
                }
                refusal.withLock { $0 = $0 ?? reason }
                return false
            }
            return onText(finished)
        }
    }
}
