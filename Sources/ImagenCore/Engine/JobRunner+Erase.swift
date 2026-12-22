import CoreGraphics
import Foundation

/// Remove on LaMa: the brushed area filled from its surroundings, in well under a second, instead of FLUX editing the
/// crop by instruction. Only for a Remove the job named itself, never for a person (removed whole, by FLUX).
extension JobRunner {
    /// LaMa works at 800 × 800: the crop is planned at this side, then stretched to the model's input and back.
    static let eraseSide = 800

    /// The finished Remove when LaMa did it; nil when it doesn't apply (FLUX goes on as before).
    func eraseIfInstalled(_ request: JobRequest, target: String, edit: EditInput,
                          events: @escaping @Sendable (JobEvent) -> Void) async throws -> JobResult? {
        guard target != ObjectNamer.personName,
              catalog.variants.contains(where: { $0.engine == .coreMLInpainter && store.isPresent($0, in: catalog) })
        else { return nil }
        let plan = try await choosePlan(style: .standard, task: .remove, kind: .erase, events: events)
        let work = try await Self.offActor { try edit.engineWork(side: Self.eraseSide, seed: 0, erasing: true) }
        guard work.runs.count == 1, case let .inpaint(image, mask) = try work.runs[0].input(nil) else {
            throw CompositeError.failed
        }
        events(.generating(0))
        let patch: CGImage
        do {
            patch = try await inpainter.inpaint(InpaintRequest(variant: plan.variant, modelDirectory: store.root,
                                                               image: image, mask: mask))
        } catch {
            if error is CancellationError || Task.isCancelled { throw JobError.cancelled }
            if (error as? EngineFailure)?.isModelMissing == true { throw JobError.modelMissing }
            throw JobError.engine(Self.message(error))
        }
        try Task.checkCancellation()
        let finished = try await Self.offActor { try work.finish(patch) }
        let result = try await save(finished, request: request, references: [], variant: plan.variant, seed: 0)
        events(.finished(result.file))
        return result
    }
}
