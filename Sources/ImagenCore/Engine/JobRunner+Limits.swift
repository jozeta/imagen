import CoreGraphics
import Foundation

/// The owner's content limits (`ContentLimits`), checked before anything loads.
extension JobRunner {
    /// The content limits on the user's text, with faces looked for in the references (Create) or the opened image
    /// (edits), only when the text would be refused with a face.
    func checkLimits(_ request: JobRequest, references: [CGImage]) async throws {
        let text = [request.prompt, request.removeTarget ?? ""].joined(separator: " ")
        try Self.requireAllowed(text, hasFace: false)
        guard case .refused = ContentLimits.check(prompt: text, referencesHaveFace: true) else { return }
        var images = references
        if request.task != .create, let source = request.source {
            images.append(try await Self.offActor { ReferenceScaling.scaled(source) })
        }
        let hasFace = await anyFace(in: images)
        try Task.checkCancellation()
        try Self.requireAllowed(text, hasFace: hasFace)
    }

    func anyFace(in references: [CGImage]) async -> Bool {
        for reference in references where await faceDetector(reference) { return true }
        return false
    }

    static func requireAllowed(_ text: String, hasFace: Bool) throws {
        if case let .refused(reason) = ContentLimits.check(prompt: text, referencesHaveFace: hasFace) {
            throw JobError.contentRefused(reason)
        }
    }
}
