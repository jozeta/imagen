import CoreGraphics
import Foundation

#if DEBUG
public extension StudioState {
    /// Debug builds only (`ScreenshotScene`): shows `scene` without starting a job or a download. The history shows
    /// only the scene's own finished image, never the user's.
    func stage(_ scene: ScreenshotScene) async throws {
        history = []
        switch scene {
        case let .editMask(url, prompt):
            let load = loadImage
            let image = try await Task.detached(priority: .userInitiated) { try load(url) }.value
            mode = .edit
            editTask = .replace
            editPrompt = prompt
            source = image
            sourceName = url.lastPathComponent
            strokes = Self.screenshotStrokes(width: CGFloat(image.width), height: CGFloat(image.height))
            brushRadius = strokes.first?.radius ?? brushRadius
        case .editEmpty:
            mode = .edit
        case let .noModels(prompt):
            // `AppServices` shows every feature as needing a model.
            mode = .create
            self.prompt = prompt
        case let .done(url, prompt):
            mode = .create
            self.prompt = prompt
            shownPrompt = prompt
            phase = .done(url)
            history = [HistoryItem(file: url, date: Date(), task: .create, style: style, prompt: prompt,
                                   variantID: "", seed: 0, width: 0, height: 0)]
        case let .references(urls, prompt, chosen):
            mode = .create
            restoreStyle(chosen)
            self.prompt = prompt
            let load = loadImage
            references = try await Task.detached(priority: .userInitiated) {
                try urls.map { ReferenceImage(image: try load($0), name: $0.lastPathComponent) }
            }.value
        case let .improve(prompt, original, chosen):
            mode = .create
            restoreStyle(chosen)
            self.prompt = prompt
            improvement = Improvement(original: original, improved: prompt)
        case let .styles(url, prompt, chosen):
            mode = .create
            // Not reported: a screenshot doesn't change the user's saved choice.
            restoreStyle(chosen)
            self.prompt = prompt
            shownPrompt = prompt
            phase = url.map { .done($0) } ?? .idle
            history = url.map { [HistoryItem(file: $0, date: Date(), task: .create, style: style, prompt: prompt,
                                             variantID: "", seed: 0, width: 0, height: 0)] } ?? []
        }
    }

    /// Five horizontal strokes over the lower middle of the image.
    private static func screenshotStrokes(width: CGFloat, height: CGFloat) -> [BrushStroke] {
        let radius = min(max(height * 0.045, brushRadii.lowerBound), brushRadii.upperBound)
        return [0.50, 0.57, 0.64, 0.71, 0.78].map { row in
            BrushStroke(points: stride(from: 0.15, through: 0.89, by: 0.02).map { CGPoint(x: width * $0, y: height * row) },
                        radius: radius, erases: false)
        }
    }
}
#endif
