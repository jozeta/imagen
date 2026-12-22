import CoreGraphics
import Foundation

/// Upscale: the whole image through the upscaler engine (never FLUX). It takes no text: any the request carries (left
/// in the prompt field) is dropped first, so the content limits, which judge the job's text as for every job, refuse
/// nothing, and the history records none. The size is checked before the model is
/// chosen, the model's files before it runs, and the result is saved as it comes back.
extension JobRunner {
    func performUpscale(_ request: JobRequest, events: @escaping @Sendable (JobEvent) -> Void) async throws -> JobResult {
        var request = try await proven(request)
        request.prompt = ""
        request.originalPrompt = nil
        request.removeTarget = nil
        guard let source = request.source else { throw JobError.missingSource }
        guard let factor = request.upscaleFactor else { throw JobError.missingUpscaleFactor }
        guard source.width >= Compositor.minimumSourceSide, source.height >= Compositor.minimumSourceSide else {
            throw JobError.imageTooSmall
        }
        if factor.unavailable(width: source.width, height: source.height) != nil {
            throw JobError.upscaleTooLarge(factor)
        }
        try await checkLimits(request, references: [])
        let plan = try await choosePlan(style: request.style, task: .upscale, kind: .upscale, events: events)
        let upscaleRequest = UpscaleRequest(variant: plan.variant, modelDirectory: store.root, image: source,
                                            factor: factor)
        let image: CGImage
        do {
            image = try await upscaler.upscale(upscaleRequest) { events(.generating($0)) }
        } catch {
            if error is CancellationError || Task.isCancelled { throw JobError.cancelled }
            if (error as? EngineFailure)?.isModelMissing == true { throw JobError.modelMissing }
            throw JobError.engine(Self.message(error))
        }
        try Task.checkCancellation()
        let result = try await save(image, request: request, references: [], variant: plan.variant, seed: 0)
        events(.finished(result.file))
        return result
    }
}
