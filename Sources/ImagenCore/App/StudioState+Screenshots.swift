import CoreGraphics
import Foundation

#if DEBUG
public extension StudioState {
    /// Debug builds only (`ScreenshotScene`): shows `scene` without starting a job or a download. The history shows
    /// only the scene's own finished image, never the user's.
    func stage(_ scene: ScreenshotScene) async throws {
        stageFinished(nil, prompt: "")
        switch scene {
        case let .editMask(url, prompt):
            let load = loadImage
            let image = try await Task.detached(priority: .userInitiated) { try load(url) }.value
            mode = .edit
            editTask = .replace
            editPrompt = prompt
            stageSource(image, name: url.lastPathComponent,
                        strokes: Self.screenshotStrokes(width: CGFloat(image.width), height: CGFloat(image.height)))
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
            stageFinished(url, prompt: prompt)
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
        case let .extend(url, prompt, layout):
            editPrompt = prompt
            try await stageEdit(url, task: .extend)
            chooseExtendLayout(layout)
        case let .upscale(url, factor):
            try await stageEdit(url, task: .upscale)
            chooseUpscaleFactor(factor)
        case let .select(url, points):
            try await stageEdit(url, task: .replace)
            restoreMaskTool(.select)
            try await stageClicks(points)
        case let .styles(url, prompt, chosen):
            mode = .create
            // Not reported: a screenshot doesn't change the user's saved choice.
            restoreStyle(chosen)
            self.prompt = prompt
            stageFinished(url, prompt: prompt)
        }
    }

    /// Edit with `task` chosen and the image at `url` open, without a mask.
    private func stageEdit(_ url: URL, task: ImageTask) async throws {
        let load = loadImage
        let image = try await Task.detached(priority: .userInitiated) { try load(url) }.value
        mode = .edit
        editTask = task
        stageSource(image, name: url.lastPathComponent, strokes: [])
    }

    /// Runs each click in order through the segmenter, waiting for each (a click while one decodes is ignored).
    private func stageClicks(_ points: [ScreenshotClick]) async throws {
        guard let source else { return }
        let width = CGFloat(source.width), height = CGFloat(source.height)
        for click in points {
            let point = CGPoint(x: min(click.across * width, width - 1), y: min(click.down * height, height - 1))
            select(at: point, mode: click.mode)
            while isSelecting { try await Task.sleep(for: .milliseconds(10)) }
        }
    }

    /// The image to edit and its mask.
    internal func stageSource(_ image: CGImage, name: String, strokes: [BrushStroke]) {
        source = image
        sourceName = name
        maskLayers = strokes.map(MaskLayer.stroke)
        updateExtendLayout(keepingChoice: false)
        updateUpscaleFactor()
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
