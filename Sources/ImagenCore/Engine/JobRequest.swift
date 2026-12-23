import CoreGraphics
import CryptoKit

/// What the user asked for. `source` and `maskLayers` are for edits (Replace and Remove need both, Instruct needs
/// `source`, Extend needs `source` and `layout`); `aspect` and `references` are for Create. `removeTarget` names what
/// Remove takes away (optional, see `ProfilePreset.styledPrompt`). `seed` is random unless given (tests give one to be deterministic).
public struct JobRequest: Sendable {
    public var task: ImageTask
    /// The look, from the Style menu.
    public var style: Style
    public var prompt: String
    public var aspect: AspectRatio
    public var source: CGImage?
    /// Replace and Remove: the mask, brush strokes and selected regions in order (`Mask.render`).
    public var maskLayers: [MaskLayer]
    public var removeTarget: String?
    /// Create only (edits ignore them): 0–3 reference images, in the order "image 1", "image 2"… The job scales its
    /// own copies, so changing the list after the job starts changes nothing for it.
    public var references: [CGImage]
    /// The user's text before ✨ Improve rewrote it into `prompt` (kept in the history); nil when not improved.
    public var originalPrompt: String?
    /// Extend only: the shape the opened image grows to.
    public var layout: ExtendLayout?
    /// Upscale only: how much larger.
    public var upscaleFactor: UpscaleFactor?
    public var seed: UInt64?
    /// Create with an Uncensored style: phrases for Z-Image Base's negative prompt (other models ignore them).
    public var avoid: [AvoidChoice] = []
    /// Edits: the opened file's `provenance` metadata as the file states it. Untrusted: the job checks it against
    /// `source`'s pixels with this Mac's key (`JobRunner+Provenance`) and sets `sourceIsProven` on its own copy.
    public var sourceStamp: String?
    /// Create: a reference's file claims a provenance stamp (imagen made it, maybe Uncensored). Never checked: a claim
    /// only makes the content limits stricter (`JobRunner.checkLimits`).
    public var referencesClaimStamp = false
    /// Set only by the job, after the stamp matched `source`: imagen made the opened image.
    var sourceIsProven = false
    /// This Mac's key, read by the job when it starts (a Mac that locks during the job still stamps its image).
    var provenanceKey: SymmetricKey?

    /// An input claims provenance, proven or not: the job is judged as sexual context and its image carries the claim.
    var claimsProvenance: Bool {
        sourceIsProven || (task != .create && source != nil && sourceStamp != nil)
            || (task == .create && referencesClaimStamp && !usedReferences.isEmpty)
    }

    public init(task: ImageTask, style: Style, prompt: String, aspect: AspectRatio = .square, source: CGImage? = nil,
                strokes: [BrushStroke] = [], maskLayers: [MaskLayer] = [], removeTarget: String? = nil,
                references: [CGImage] = [],
                originalPrompt: String? = nil, layout: ExtendLayout? = nil, upscaleFactor: UpscaleFactor? = nil,
                seed: UInt64? = nil) {
        self.task = task
        self.style = style
        self.prompt = prompt
        self.aspect = aspect
        self.source = source
        // Layers win when given; otherwise the strokes are the layers.
        self.maskLayers = maskLayers.isEmpty ? strokes.map(MaskLayer.stroke) : maskLayers
        self.removeTarget = removeTarget
        self.references = references
        self.originalPrompt = originalPrompt
        self.layout = layout
        self.upscaleFactor = upscaleFactor
        self.seed = seed
    }

    /// The mask's brush strokes, in order.
    public var strokes: [BrushStroke] { maskLayers.compactMap(\.stroke) }

    /// Reference images count for Create only.
    var usedReferences: [CGImage] { task == .create ? references : [] }

    /// The kind of model work, which decides the memory peak: Remove is an instruct edit of the crop (see `EditInput`),
    /// Create with references is reference work, every other task its own kind.
    public var workKind: WorkKind {
        if task == .remove { return .instruct }
        // Z-Image's Replace is image to image on the crop (its own measured peaks); never reference work.
        if task == .replace, style.isAdult { return .replace }
        if !usedReferences.isEmpty { return .reference }
        return task.workKind
    }
}
