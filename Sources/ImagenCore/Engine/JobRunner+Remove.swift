import CoreGraphics

extension JobRunner {
    /// Remove without a name: "remove the <name>" from `objectNamer` (on this Mac: "person" whenever a person overlaps
    /// the brushed area, else what the area shows, else "object"). The name goes through the content limits like typed
    /// text, with the opened image's faces. Nil for every other job, and for a Remove that came with a name (already
    /// checked).
    func removePrompt(_ request: JobRequest, references: [CGImage], edit: EditInput?) async throws -> String? {
        guard request.task == .remove, ProfilePreset.removeInstructionTarget(request.removeTarget) == nil,
              let edit, let bounds = edit.brushedBounds else { return nil }
        var named = request
        named.removeTarget = await objectNamer(edit.source, bounds)
        try Task.checkCancellation()
        try await checkLimits(named, references: references)
        return try ProfilePreset.styledPrompt("", style: request.style, task: .remove, removeTarget: named.removeTarget)
    }
}
