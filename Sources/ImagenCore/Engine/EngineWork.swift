import CoreGraphics
import Foundation

/// The image an edit starts from, and for Replace and Remove the mask over it, for Extend the layout.
struct EditInput {
    let source: CGImage
    let mask: CGImage?
    /// Remove: the crop is edited by instruction ("remove the <name>") instead of inpainted, then blended back.
    let instructOnCrop: Bool
    let layout: ExtendLayout?

    /// Nil for Create, and for Upscale, which isn't a FLUX edit (`JobRunner+Upscale`). Checks the source and renders
    /// the mask before anything is downloaded or loaded.
    init?(_ request: JobRequest) throws {
        guard request.task != .create, request.task.engine == .flux2 else { return nil }
        guard let source = request.source else { throw JobError.missingSource }
        // Too little image to edit sensibly (the model needs at least 256 px, so smaller crops are scaled up, but not from nothing).
        guard source.width >= Compositor.minimumSourceSide, source.height >= Compositor.minimumSourceSide else {
            throw JobError.imageTooSmall
        }
        self.source = source
        instructOnCrop = request.task == .remove
        if request.task == .extend {
            guard let layout = request.layout else { throw JobError.layoutUnavailable(nil, .alreadyThatShape) }
            self.layout = layout
            mask = nil
        } else if request.task == .instruct {
            layout = nil
            mask = nil
        } else {
            // Replace and Remove.
            layout = nil
            mask = try Mask.render(request.maskLayers, size: CGSize(width: source.width, height: source.height))
        }
    }

    /// Replace and Remove: the bounds of what was brushed (pixels, origin top left), for naming it (`ObjectNamer`).
    var brushedBounds: CGRect? {
        mask.flatMap(Mask.bounds(of:))
    }

    /// Extend: throws `JobError.layoutUnavailable` when the layout can't be planned at a side (nil for other edits).
    var layoutCheck: (@Sendable (Int) throws -> Void)? {
        guard let layout else { return nil }
        let size = CGSize(width: source.width, height: source.height)
        return { side in
            if case let .failure(reason) = ExtendGeometry.plan(source: size, layout: layout, side: side) {
                throw JobError.layoutUnavailable(layout, reason)
            }
        }
    }

    /// Throws `CompositeError.failed` if the source or mask can't be cropped or scaled, and
    /// `JobError.layoutUnavailable` when the Extend layout doesn't fit the image at `side`. `erasing` (Remove on LaMa):
    /// the crop is inpainted over the whole area the blend replaces instead of edited by instruction.
    func engineWork(side: Int, seed: UInt64, erasing: Bool = false) throws -> EngineWork {
        if let layout { return try extendWork(layout, side: side, seed: seed) }
        let imageSize = CGSize(width: source.width, height: source.height)
        guard let mask else {
            // Instruct: the whole image within a side² pixel budget; the result is saved at that size.
            // An image under 256 px on a side is generated, and saved, scaled up to 256 on its short side.
            guard let size = Compositor.upscaledForModel(Compositor.modelSize(for: imageSize, side: side), side: side) else {
                throw JobError.sizeUnavailable
            }
            guard let scaled = Scaler.rgba(source, size: size) else { throw CompositeError.failed }
            return EngineWork(input: .instruct(image: scaled), size: size) { $0 }
        }
        // Replace and Remove: the crop around the mask at the model size; the patch is blended back at full size.
        guard let bounds = Mask.bounds(of: mask) else { throw MaskError.empty }
        let crop = Compositor.cropRect(maskBounds: bounds, imageSize: imageSize)
        // A crop under 256 px is scaled up for the model; the patch is scaled back down to the crop when blended.
        guard let size = Compositor.upscaledForModel(Compositor.modelSize(for: crop.size, side: side), side: side) else {
            throw JobError.areaTooThin
        }
        guard let image = source.cropping(to: crop).flatMap({ Scaler.rgba($0, size: size) }),
              let cropMask = mask.cropping(to: crop).flatMap({ Scaler.grey($0, size: size) }) else {
            throw CompositeError.failed
        }
        let blend = try Self.blendMask(mask, crop: crop, removing: instructOnCrop)
        guard let unknown = blend.mask.cropping(to: crop).flatMap({ Scaler.grey($0, size: size) }) else {
            throw CompositeError.failed
        }
        let input: EngineInput = erasing && instructOnCrop ? .inpaint(image: image, mask: unknown)
            : instructOnCrop ? .instruct(image: image) : .inpaint(image: image, mask: cropMask)
        return EngineWork(input: input, size: size) { [source] patch in
            let matched = try Self.colourMatched(patch, photo: image, unknown: unknown)
            return try Compositor.blend(original: source, patch: matched, at: crop, mask: blend.mask,
                                       featherPixels: blend.feather)
        }
    }

    /// The patch with the model's colour drift around the blended area taken out (`ColourMatch`). `photo` is the crop
    /// the model was given and `unknown` the blend mask, both at the model's size; any part of the mask counts as
    /// unknown. A patch of another size is returned as it is.
    private static func colourMatched(_ patch: CGImage, photo: CGImage, unknown: CGImage) throws -> CGImage {
        let width = patch.width, height = patch.height
        guard photo.width == width, photo.height == height, unknown.width == width, unknown.height == height else {
            return patch
        }
        guard let patchBytes = Compositor.rgbaBuffer(of: patch, width: width, height: height),
              let photoBytes = Compositor.rgbaBuffer(of: photo, width: width, height: height),
              let unknownBytes = Mask.greyBytes(of: unknown) else { throw CompositeError.failed }
        let matched = ColourMatch.matched(patch: patchBytes, photo: photoBytes,
                                          unknown: unknownBytes.map { $0 > 0 ? 255 : 0 }, width: width, height: height)
        guard let image = Compositor.image(from: matched, width: width, height: height) else {
            throw CompositeError.failed
        }
        return image
    }

    /// How the patch goes back over the source. Replace: softened only inside the brush, so nothing outside it changes
    /// and the model's object keeps its full strength to the brush's edge. Remove: a little past the brush, softened
    /// outward, so no outline of the object stays at the edge. Sizes scale with the crop's short side (Replace 2 %,
    /// Remove 4 %).
    private static func blendMask(_ mask: CGImage, crop: CGRect,
                                  removing: Bool) throws -> (mask: CGImage, feather: CGFloat) {
        let side = min(crop.width, crop.height)
        // Shaped within the crop only (the blend never reaches past it): a 64 MP mask would take seconds.
        let area = crop.integral
        let areaWidth = Int(area.width), areaHeight = Int(area.height)
        guard let cropped = mask.cropping(to: area), cropped.width == areaWidth, cropped.height == areaHeight,
              var bytes = Mask.greyBytes(of: cropped) else { throw CompositeError.failed }
        let feather: CGFloat
        if removing {
            // Grown by the feather's own reach, so the brush's edge is fully replaced and only beyond it fades.
            feather = max(8, 0.04 * side)
            bytes = MaskShaping.dilated(bytes, width: areaWidth, height: areaHeight, radius: Int(feather.rounded(.up)))
        } else {
            bytes = MaskShaping.featheredInside(bytes, width: areaWidth, height: areaHeight,
                                                radius: Int(max(4, 0.02 * side).rounded()))
            feather = 0
        }
        let width = mask.width
        var full = [UInt8](repeating: 0, count: width * mask.height)
        for row in 0..<areaHeight {
            let target = (Int(area.minY) + row) * width + Int(area.minX)
            full.replaceSubrange(target..<(target + areaWidth), with: bytes[(row * areaWidth)..<((row + 1) * areaWidth)])
        }
        guard let shaped = Mask.greyImage(full, width: width, height: mask.height) else { throw CompositeError.failed }
        return (shaped, feather)
    }

    /// Extend: one run per pass. Pass 1 extends the source's work copy (also its reference); Zoom out's pass 2 extends
    /// pass 1's raw output (its reference too). The original is pasted back once, over the last run's output.
    private func extendWork(_ layout: ExtendLayout, side: Int, seed: UInt64) throws -> EngineWork {
        let geometry: ExtendGeometry
        switch ExtendGeometry.plan(source: CGSize(width: source.width, height: source.height), layout: layout, side: side) {
        case let .success(planned): geometry = planned
        case let .failure(reason): throw JobError.layoutUnavailable(layout, reason)
        }
        let rect = geometry.workSourceRect
        guard let pixels = Compositor.rgbaBuffer(of: source, width: Int(rect.width), height: Int(rect.height)),
              let workSource = Compositor.image(from: pixels, width: Int(rect.width), height: Int(rect.height)) else {
            throw CompositeError.failed
        }
        let runs = geometry.passes.enumerated().map { index, pass in
            EngineRun(size: pass.canvas) { previous in
                let passSource = index == 0 ? workSource : previous
                guard let passSource, let canvas = ExtendCanvas.canvas(for: pass, source: passSource, seed: seed),
                      let mask = ExtendCanvas.mask(for: pass, ramp: geometry.ramp) else {
                    throw CompositeError.failed
                }
                return .extend(canvas: canvas, mask: mask, reference: passSource)
            }
        }
        return EngineWork(runs: runs) { [source] generated in
            try ExtendCanvas.finish(original: source, generated: generated, geometry: geometry)
        }
    }
}

/// One engine run: its size, and its input, built (off the actor) from the previous run's output (nil for the first).
struct EngineRun {
    let width: Int
    let height: Int
    let input: (CGImage?) throws -> EngineInput

    init(size: CGSize, input: @escaping (CGImage?) throws -> EngineInput) {
        width = Int(size.width)
        height = Int(size.height)
        self.input = input
    }
}

/// The engine runs, in order, and what turns the last one's output into the image to save.
struct EngineWork {
    let runs: [EngineRun]
    let finish: (CGImage) throws -> CGImage

    init(runs: [EngineRun], finish: @escaping (CGImage) throws -> CGImage) {
        self.runs = runs
        self.finish = finish
    }

    /// One run from a ready input.
    init(input: EngineInput, size: CGSize, finish: @escaping (CGImage) throws -> CGImage) {
        self.init(runs: [EngineRun(size: size) { _ in input }], finish: finish)
    }

    /// Create, from text alone or guided by the (already scaled) reference images.
    static func create(_ size: (width: Int, height: Int), references: [CGImage] = []) -> EngineWork {
        EngineWork(input: references.isEmpty ? .text : .reference(images: references),
                   size: CGSize(width: size.width, height: size.height)) { $0 }
    }
}
