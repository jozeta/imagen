import CoreGraphics
import Foundation

/// Upscale in the studio: which factors the opened image allows (the result stays within `OutputLimits.maxPixels`),
/// the chosen one, its note, and starting the job. No text, no mask, no style: the upscaler takes only the image.
public extension StudioState {
    /// Every factor in order, with why it can't be used on the opened image (nil: it can). Empty without an image.
    var upscaleFactors: [(factor: UpscaleFactor, unavailable: UpscaleUnavailable?)] {
        guard let source else { return [] }
        return UpscaleFactor.allCases.map { ($0, $0.unavailable(width: source.width, height: source.height)) }
    }

    /// The note under the factors while Upscale is chosen: the size the result will be.
    var upscaleNote: String? {
        guard editTask == .upscale, let source, let upscaleFactor else { return nil }
        return "Will be \(source.width * upscaleFactor.rawValue) × \(source.height * upscaleFactor.rawValue)."
    }

    /// Chooses a factor; one the opened image doesn't allow is ignored.
    func chooseUpscaleFactor(_ factor: UpscaleFactor) {
        guard upscaleFactors.contains(where: { $0.factor == factor && $0.unavailable == nil }) else { return }
        upscaleFactor = factor
    }
}

extension StudioState {
    /// A new image: picks the first factor it allows (nil when none does).
    func updateUpscaleFactor() {
        upscaleFactor = upscaleFactors.first { $0.unavailable == nil }?.factor
    }

    /// Starts Upscale with the chosen factor; the canvas and history show "Upscaled ×N".
    func startUpscale(_ source: CGImage) {
        guard let upscaleFactor else { return }
        start(JobRequest(task: .upscale, style: editStyle, prompt: "", source: source, upscaleFactor: upscaleFactor),
              shownPrompt: Self.upscaledCaption(upscaleFactor))
    }
}
