import CoreGraphics

extension JobRunner {
    /// Remove without a name: "remove the <what the brushed area shows>" (`objectNamer`, on this Mac), or "remove the
    /// object" when nothing is named ("remove the person" when the area shows a face). The name goes through the
    /// content limits like typed text, with the opened image's faces. Nil for every other job, and for a Remove that
    /// came with a name (already checked).
    func removePrompt(_ request: JobRequest, references: [CGImage], edit: EditInput?) async throws -> String? {
        guard request.task == .remove, ProfilePreset.removeInstructionTarget(request.removeTarget) == nil,
              let area = edit?.brushedArea else { return nil }
        var named = request
        if let name = await objectNamer(area) {
            named.removeTarget = name
        } else {
            // Nothing named over a face could be clothing: take the person out rather than "the object".
            named.removeTarget = await faceDetector(area) ? ObjectNamer.personName : ProfilePreset.removeFallbackTarget
        }
        try Task.checkCancellation()
        try await checkLimits(named, references: references)
        return try ProfilePreset.styledPrompt("", style: request.style, task: .remove, removeTarget: named.removeTarget)
    }
}
