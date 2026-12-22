import CoreGraphics
import Foundation

/// Extend in the studio: which layouts the opened image allows at the tier's edit size, the chosen one, its preview
/// size and note, and starting the job. The description is optional and no mask is painted.
public extension StudioState {
    /// Every layout in order, with why it can't be used on the opened image (nil: it can). Empty without an image.
    var extendLayouts: [(layout: ExtendLayout, unavailable: ExtendUnavailable?)] {
        guard let source else { return [] }
        let reasons = ExtendGeometry.availability(source: CGSize(width: source.width, height: source.height),
                                                  side: extendSide)
        return ExtendLayout.allCases.map { ($0, reasons[$0] ?? nil) }
    }

    /// The chosen layout's plan for the opened image, nil without one.
    var extendGeometry: ExtendGeometry? {
        guard let source, let extendLayout else { return nil }
        return try? ExtendGeometry.plan(source: CGSize(width: source.width, height: source.height), layout: extendLayout,
                                        side: extendSide).get()
    }

    /// The size the image will grow to (for the canvas's outline).
    var extendPreviewSize: CGSize? { extendGeometry?.finalSize }

    /// The note under the layouts while Extend is chosen: the size the model will work at, and the cap if it applies.
    var extendNote: String? {
        guard mode == .edit, editTask == .extend, let geometry = extendGeometry else { return nil }
        let size = "\(Int(geometry.workCanvas.width)) × \(Int(geometry.workCanvas.height))"
        let note = "Will be made at \(size), then scaled to your image."
        let cap = ExtendGeometry.maxOutputPixels / 1_000_000
        return geometry.outputScale < 1 ? note + " The result will be made smaller to stay under \(cap) megapixels." : note
    }

    /// Chooses a layout; one the opened image doesn't allow is ignored.
    func chooseExtendLayout(_ layout: ExtendLayout) {
        guard extendLayouts.contains(where: { $0.layout == layout && $0.unavailable == nil }) else { return }
        extendLayout = layout
    }

    /// The tier's edit size changed: a chosen layout that no longer fits gives way to the first one that does.
    func setExtendSide(_ side: Int) {
        guard side != extendSide else { return }
        extendSide = side
        updateExtendLayout(keepingChoice: true)
    }
}

extension StudioState {
    /// Picks the first layout the image allows (a new image), or keeps the chosen one while it still fits.
    func updateExtendLayout(keepingChoice: Bool) {
        let usable = extendLayouts.filter { $0.unavailable == nil }.map(\.layout)
        if keepingChoice, let extendLayout, usable.contains(extendLayout) { return }
        extendLayout = usable.first
    }

    /// Starts Extend with the chosen layout; the canvas shows the text, or which layout was used.
    func startExtend(_ source: CGImage) {
        guard let extendLayout else { return }
        let text = editPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        start(JobRequest(task: .extend, style: editStyle, prompt: text, source: source, layout: extendLayout),
              shownPrompt: text.isEmpty ? Self.extendedCaption(extendLayout) : text)
    }
}
