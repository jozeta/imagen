import CoreGraphics
import Foundation

/// The owner's content limits (`ContentLimits`), checked before anything loads.
extension JobRunner {
    /// The content limits on the user's text, with faces looked for in the references (Create) or the opened image
    /// (edits), only when the text would be refused with a face.
    func checkLimits(_ request: JobRequest, references: [CGImage]) async throws {
        let text = [request.prompt, request.removeTarget ?? ""].joined(separator: " ")
        // An Adult style's look is sexual on its own: its prompt is judged as if it said so. So is an edit of an image
        // whose file claims a stamp, proven or not (imagen-made, maybe Uncensored): no minor term at all, so a stamped
        // chain never leads to a child. Only the face exemption below needs the proof.
        let adult = request.style.isAdult || request.claimsProvenance
        try Self.requireAllowed(text, hasFace: false, sexualContext: adult)
        guard case .refused = ContentLimits.check(prompt: text, referencesHaveFace: true, sexualContext: adult) else {
            return
        }
        var images = references
        // A proven opened image is imagen's own: its faces are made up (the minors rule above never looks at faces).
        if request.task != .create, !request.sourceIsProven, let source = request.source {
            images.append(try await Self.offActor { ReferenceScaling.scaled(source) })
        }
        let hasFace = await anyFace(in: images)
        try Task.checkCancellation()
        try Self.requireAllowed(text, hasFace: hasFace, sexualContext: adult)
    }

    func anyFace(in references: [CGImage]) async -> Bool {
        for reference in references where await faceDetector(reference) { return true }
        return false
    }

    /// Adult styles make images from text, or Replace part of an image imagen proved it made (on Z-Image), never with
    /// references; Create takes at most `ReferenceScaling.maxCount` references.
    static func checkInputs(_ request: JobRequest) throws {
        if request.style.isAdult, request.task == .replace, !request.sourceIsProven {
            throw JobError.adultNeedsImagenImage
        }
        if request.style.isAdult, ![.create, .replace].contains(request.task) || !request.usedReferences.isEmpty {
            throw JobError.adultTextOnly
        }
        guard request.usedReferences.count <= ReferenceScaling.maxCount else {
            throw JobError.tooManyReferences(max: ReferenceScaling.maxCount)
        }
    }

    static func requireAllowed(_ text: String, hasFace: Bool, sexualContext: Bool = false) throws {
        if case let .refused(reason) = ContentLimits.check(prompt: text, referencesHaveFace: hasFace,
                                                           sexualContext: sexualContext) {
            throw JobError.contentRefused(reason)
        }
    }
}
