# Click-to-select: plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** in Replace and Remove, a **Select** tool beside the brush: click an object and SAM 2.1 Tiny (Core ML, Neural
Engine) outlines it as the mask; Shift-click adds, Option-click takes away, the brush refines, ⌘Z undoes; the model is
a catalog entry downloaded like the others, and the existing Replace/Remove pipeline runs on the mask unchanged.

**Architecture:** a third catalog engine `coreml-segmenter` with task/work kind `select` (sizeless peak, never a job);
nine plain pinned files (three `.mlpackage` folders), downloaded by the existing per-file downloader. The mask becomes an
ordered list of `MaskLayer`s (brush strokes and SAM regions) rendered into the same 8-bit mask. `ImagenCore` holds the
geometry (stretched 1024 frame, 256² logits → pixels, cleaning, dilation) and a `SegmentEngine` protocol;
`ImagenEngineCoreML` runs the three models (embedding cached per opened image, per-model CPU fallback) and reuses
`CompiledModelCache` with one sidecar per package. `JobRunner` plans each click through `choosePlan` and the memory
guard without evicting FLUX's kept model. The UI never names a model.

**Tech Stack:** Swift 6 tools / Swift 5 mode, SwiftUI, Core ML, CoreVideo, Accelerate (vImage), Vision (saliency),
Låda Glass.

**Spec:** `docs/superpowers/specs/2026-12-22-click-to-select-design.md` (rulings, I/O facts, mapping, edge cases). Binding
numbers below come from it and from the spike (`.superpowers/sdd/m2-upscale/spike-upscale-select.md` part B).

## Global Constraints

- The studio never asks the user to pick a model; `ModelSelector` picks. Jobs and clicks never download; downloads only
  on the user's Download press. Network only to `huggingface.co` (and its CDN redirects, as today). Core ML gets only
  local file URLs of verified packages and their stamped compiled copies.
- Catalog entry (exact):
  - component `segmenter-sam2-1-tiny`: role `segmenter`, repo `apple/coreml-sam2.1-tiny`, revision
    `39ae0a8a83e5e6cd196e804bf7cccc5f8171f306`, installPath `segmenters/sam2-1-tiny`, files (path, size, SHA-256), no
    `unpack`, no `installName`:
    - `SAM2_1TinyImageEncoderFLOAT16.mlpackage/Manifest.json` 617 `dd72aa75e3f2f92d0653696bf4d8350d87690d92b116b34912fe640f2b116e08`
    - `SAM2_1TinyImageEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/model.mlmodel` 154,372 `6cbc50301ee3ff4a9366083f9647e1f06762759542d8dd0fac394ebc3682cce7`
    - `SAM2_1TinyImageEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/weights/weight.bin` 67,069,504 `eab96eb8ff35720c79eedc0cac2a4ef32d685f9c994c39736027078528c48a97`
    - `SAM2_1TinyPromptEncoderFLOAT16.mlpackage/Manifest.json` 617 `0c0f9b80f0445017dac52f81e93aeb50b9c2c9918708c882df4a65671fda2bd4`
    - `SAM2_1TinyPromptEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/model.mlmodel` 20,618 `3a83c167d8bd63e80f86349a78c2ab0527ce97eca1f848a4ce57fe5351241fa3`
    - `SAM2_1TinyPromptEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/weights/weight.bin` 2,101,056 `af466cf28ef8838f409c2bfd8cc0049b9efbf9db335d60a57dbfc5160af883f2`
    - `SAM2_1TinyMaskDecoderFLOAT16.mlpackage/Manifest.json` 617 `dc6121b61ac560498080d55f9d5fb293cdb305f942a85adb5b71dc8e9d14a8aa`
    - `SAM2_1TinyMaskDecoderFLOAT16.mlpackage/Data/com.apple.CoreML/model.mlmodel` 75,167 `4601f302d4c6936e15de3a22089c2afe1fa009ef703f82147ff829b4be677577`
    - `SAM2_1TinyMaskDecoderFLOAT16.mlpackage/Data/com.apple.CoreML/weights/weight.bin` 10,222,400 `f5a8635981199fa1199007ed6798c61a326288548b74553b3c2ddb932fcdc8de`
    (total 79,644,968 bytes).
  - variant `sam2-1-tiny`: displayName `SAM 2.1 Tiny`, engine `coreml-segmenter`, quantization `fp16`, licence
    `Apache-2.0`, licenceURL
    `https://github.com/facebookresearch/sam2/blob/0c5f8c54321b08c451d7680e12892f8017f819ca/LICENSE`, copyright
    `© Meta Platforms, Inc. and affiliates`, componentIDs `[segmenter-sam2-1-tiny]`, peaks `[{select, 0, 536870912}]`
    (S12 may raise it), defaultSteps 1, tasks `[select]`. Listed after the upscaler.
- Model I/O: encoder `image` Image 1024² (the app's own stretched 32BGRA sRGB buffer, transparent → grey 128) →
  `image_embedding` [1,256,64,64], `feats_s0` [1,32,256,256], `feats_s1` [1,64,128,128]; prompt encoder `points`
  Float16 [1,1,2] = (x·1024/W, y·1024/H), `labels` Float16 [1,1] = 1 → `sparse_embeddings`, `dense_embeddings`;
  decoder `image_embedding`, `sparse_embedding` (singular), `dense_embedding`, `feats_s0`, `feats_s1` →
  `low_res_masks` Float16 [1,3,256,256] logits, `scores` Float16 [1,3]. Read outputs through their strides.
- Compute units `.cpuAndNeuralEngine`; per model, the first prediction error reloads that model `.cpuOnly`, retries once
  and stays on the CPU. Never `.cpuAndGPU` or `.all` (the decoder fails there).
- Mask mapping: pixel (x, y) samples logits at u = (x+½)·256/W − ½, v = (y+½)·256/H − ½, bilinear, edge-clamped;
  in when > 0. Cleaning on the 256² grid: 4-connected components and holes under 12 cells
  (`RegionMask.minimumComponentCells`) dropped/filled, the click cell's component kept. Dilation (paint regions only):
  `RegionMask.dilation(forLongSide:)` = clamp(round(0.004 × long side), 3, 12), square (`vImageMax_Planar8`).
  Preview long side ≤ 1024 (`RegionMask.previewLongSide`).
- Clicks: plain = the mask becomes this region; Shift = add; Option = take the region away (ignored on an empty mask).
  One click decodes at a time. Next outline cycles candidates by score. One mask undo stack, 100 levels
  (`StudioState.maskUndoLimit`).
- Memory guard: `.select` frees FLUX's held model and the upscaler only when the decision doesn't fit as it stands;
  every other kind frees the segmenter in the case it frees the upscaler today.
- Content limits: none for a click (no text; nothing made or saved). The Replace/Remove job's checks are unchanged.
- Raw values stored, never renamed: `ImageTask.select` (`select`), `WorkKind.select` (`select`), `ModelEngine`
  `coreml-segmenter`, `ComponentRole.segmenter` (`segmenter`), `AppFeature.select` (`select`), `MaskTool` (`brush`,
  `select`), defaults key `maskTool`.
- Untrusted files through `ImageLoader` only. Låda Glass components; keyboard accessible; 900 × 600 minimum window;
  24-hour times. No AI attribution anywhere; CHANGELOG "Unreleased"; version bump only when pushing (not here).
- GPU/ANE tests opt-in (`IMAGEN_MLX_TESTS=1`), never download, hard-link installed files into a temporary models root.

## Review Focus

1. Unchanged behaviour: every existing brush, Compositor, JobRunner, Upscale and catalog test passes with at most
   mechanical renames (`strokes:` → still accepted, `undoStroke` → `undoMask`). A strokes-only mask renders
   byte-identically to before.
2. Catalog: no FLUX or upscaler variant can list `select`; the segmenter can list nothing else; Core ML engines need
   steps 1 and exactly one component.
3. Memory guard: a click with FLUX loaded and enough memory leaves FLUX loaded (`releaseMemory` not called); a click that
   doesn't fit frees FLUX and the upscaler and decides again; a FLUX job that doesn't fit frees the segmenter.
4. Mapping: non-square images map clicks and logits to the right pixels (the stretch, not a letterbox); threshold at 0;
   dilation exact; speck cleaning keeps the clicked component.
5. Stale results: a click's result for an image that is no longer open (new open, kept result) is dropped; a warm-up
   is cancelled when a job starts.
6. Compiled cache: three packages in one component keep three sidecars; the upscaler's cache still verifies; a legacy
   `.imagen-compiled` is removed.
7. Undo: plain click → ⌘Z restores strokes and regions before it; Clear → ⌘Z restores; titles right.

---

### Task S1: catalog model for a segmenter

**Files:** `Sources/ImagenCore/Catalog/ModelCatalog.swift`, `Profiles/Profile.swift`, `Resources/catalog.json`,
`Engine/JobRunner.swift` (refuse `.select`), every exhaustive `switch` over `ImageTask` (`Views/EditToolbar.swift`
`placeholder`/`fieldLabel`/`actionTitle`/`actionHint`, `Selection/FeatureAvailability.swift`, `StudioState+Text.swift`
if it switches), tests `ModelCatalogTests`, new `Tests/ImagenCoreTests/ModelCatalogSegmenterTests.swift`.

**Interfaces:**
- `ModelEngine.coreMLSegmenter = "coreml-segmenter"`; `quantizations` `[.fp16]`; `roles` `[.segmenter]`;
  `var isCoreML: Bool { self != .flux2 }`.
- `ComponentRole.segmenter`.
- `validateEngine`: `if engine.isCoreML { fits = fits && variant.defaultSteps == 1 && Set(variant.componentIDs).count == 1 }`
  (replacing the `.coreMLUpscaler` check).
- `ImageTask.select` (`engine` `.coreMLSegmenter`, `workKind` `.select`); `WorkKind.select`;
  `WorkKind.isSizeless` true for `improve`, `upscale`, `select`.
- `JobError.unsupportedTask(ImageTask)`; `JobRunner.perform` throws it first thing for `.select`
  (`StudioState.message(for:)` copy: "That can't be run as a job." — never reached from the UI).
- `catalog.json`: the entry from Global Constraints.

- [ ] Tests first: the bundled catalog decodes; the segmenter's component (9 files, exact paths/sizes/hashes, no
  `unpack`) and variant (licence URL, copyright, peak, steps 1, tasks `[select]`, engine); `downloadSize` 79,644,968;
  refusals: FLUX variant listing `select`; upscaler listing `select`; segmenter listing `replace` or `upscale`;
  segmenter with `q8`; steps 4; two components; a `select` peak at side 512; a component role `segmenter` on a FLUX
  variant. `WorkKind.select.isSizeless`; `ImageTask.select.engine == .coreMLSegmenter`. `JobRunner.run` with a
  `.select` request throws `.unsupportedTask(.select)` and calls no engine. Existing catalog tests pass unchanged.
- [ ] Implement; `swift test`; commit "Let the catalog describe a Core ML segmenter".

### Task S2: selection, availability, Settings and downloads

**Files:** `Selection/ModelSelector.swift` (`WorkSizes.maxSide`: `(_, .select)` → 0), `Selection/FeatureAvailability.swift`
(`AppFeature.select`), `Catalog/ModelTable.swift` (nothing expected: check), `App/StudioState+Text.swift`
(`unavailableMessage` kind), `App/AppServices+Banner.swift` if it lists features, `Download/ModelDownloader.swift`
(disk need), tests `ModelSelectorTests`, `FeatureAvailabilityTests`, `ModelTableTests`, `MemoryGuardTests`,
`ModelDownloaderTests`, `StudioStateAvailabilityTests`.

**Interfaces:**
- `AppFeature.select`: `init(task: .select)`, `task` `.select`, `displayName` "Click to select", `editsImages` true.
- `AppServices` availability map includes `.select` (it iterates `AppFeature.allCases`: check).
- `unavailableMessage`: kind "a selection model" for `.select` ("Click to select needs a selection model. Download SAM 2.1
  Tiny, 80 MB, recommended for this Mac, to turn it on.").
- Download disk need: `compiled = needed.flatMap(\.files).filter { $0.installRelativePath.contains(".mlpackage/") }`
  sizes summed; `required = remaining + diskMargin + 2 * unpacked + compiled`.

- [ ] Tests first: `.select` selects `sam2-1-tiny` on small…xlarge (installed nil; installed; only FLUX installed →
  `notInstalled`); `.unsupported` → `unsupportedMac`; `FeatureAvailability.of(.select)` available / `noModel(sam)` /
  `notAvailableYet` (fixture catalog without it); `MemoryGuard.decide` on a select selection with 4 GiB free → load
  side 0, with 3 GiB → refuse; Settings row: features `[.select]`, usedFor "Editing images", size "80 MB", "16 GB",
  Recommended on small and xlarge, no Needs more memory; banner copy exact; disk check for SAM: required 1,233,031,760 bytes
  (2 × 79,644,968 + 1 GiB) — refused at one byte less, passes at exactly that (stub disk); FLUX and upscaler rows/tests unchanged.
- [ ] Implement; commit "Select SAM for click-to-select".

### Task S3: one compiled-model sidecar per package

**Files:** `Upscaling/CompiledModelCache.swift`, tests `CompiledModelCacheTests`, `UpscaleGPUTests` link helper (skips
`.imagen-compiled*`: check it still does).

**Interfaces:** `static let sidecarPrefix = ".imagen-compiled-"`; `sidecarURL` =
`folder/.imagen-compiled-<sourceFolder without extension>`; `static let legacySidecarName = ".imagen-compiled"` removed
in `compiledModel()` when present (before the trust check).

- [ ] Tests first: two caches for `A.mlpackage` and `B.mlpackage` in one fake component compile once each and both are
  reused on the second call (no compile); changing one compiled file of A recompiles A only; a legacy
  `.imagen-compiled` file is deleted and the package compiles once; every existing cache test passes with the new name.
- [ ] Implement; commit "Keep one compiled-model record per package".

### Task S4: region masks (pure geometry)

**Files:** new `Sources/ImagenCore/Segmenting/{RegionMask,SegmentGeometry}.swift`, tests new `RegionMaskTests`,
`SegmentGeometryTests`.

**Interfaces:**
- `public enum SegmentGeometry { static let encoderSide = 1024; static let logitSide = 256;
  static func promptPoint(_ point: CGPoint, imageSize: CGSize) -> CGPoint` (x·1024/W, y·1024/H, clamped to 0…1024) `}`.
- `public struct RegionMask: Equatable, Sendable`:
  - `public let point: CGPoint` (image pixels), `public let imageSize: CGSize`,
    `public let candidates: [Candidate]` (sorted by score, highest first), `public var chosen: Int` (0).
  - `public struct Candidate: Equatable, Sendable { public let logits: [Float] /* 256×256 row-major */;
    public let score: Float; public let cellCount: Int }`.
  - `public init?(point:imageSize:logits: [[Float]], scores: [Float])` — cleans each candidate, sorts by score, drops
    empty ones; nil when all are empty.
  - `static let minimumComponentCells = 12`, `static let previewLongSide = 1024`,
    `static func dilation(forLongSide: Int) -> Int` (clamp(round(0.004 × side), 3, 12)).
  - `public var bestScore: Float`, `public var hasOtherOutlines: Bool` (≥ 2 candidates whose cleaned cells differ),
    `public func nextOutline() -> RegionMask`.
  - `func pixelBounds(dilation: Int) -> CGRect?` (chosen candidate's cells > 0, mapped to pixels, ± 1 cell, + dilation,
    clipped).
  - `public func rasterize(width: Int, height: Int, dilation: Int) -> [UInt8]` (0/255, row-major) — bilinear + threshold
    inside `pixelBounds`, then `vImageMax_Planar8` with kernel 2·dilation+1 when dilation > 0.
  - `public func preview(dilated: Bool) -> CGImage` (long side ≤ 1024, aspect kept; RGBA8 premultiplied white with the
    mask as alpha; dilation scaled by preview/full).
  - `public var coverage: Double` (fraction of the image, from the preview) for announcements.
- `static func clean(_ logits: [Float], keeping cell: (Int, Int)) -> [Float]` (internal): components/holes < 12 cells
  set to −1 / +1.

- [ ] Tests first: `promptPoint` on 1000 × 500 maps (500, 250) to (512, 512) and (1000, 500) to (1024, 1024); a logits
  grid with one positive column at u = 128 on a 3000 × 1000 image lights pixel columns around x = 1500 only (stretch,
  not letterbox); threshold: logit exactly 0 is out, 0.001 in; bilinear between a −1 and +1 cell crosses at the midpoint;
  a 5-cell speck away from the click is removed, the same speck under the click kept; a 4-cell hole filled; dilation:
  a single in-pixel at 1024² grows to a 9 × 9 square (d = 4) and `dilation(forLongSide:)` gives 3 (512), 4 (1024),
  8 (2048), 12 (6000); `rasterize` equals a full-frame reference raster (no bounds) on random logits; `preview` at 4000 ×
  3000 is 1024 × 768 and agrees with a downscaled full raster except within 1 px of edges; candidates sorted by score;
  `nextOutline` cycles 0→1→2→0; `init?` nil when all candidates are ≤ 0.
- [ ] Implement (Accelerate; no Core ML); commit "Map SAM outlines to image masks".

### Task S5: mask layers through the job

**Files:** new `Sources/ImagenCore/Imaging/MaskLayer.swift`, `Imaging/Mask.swift` (`render(_ layers:size:)`; the strokes
overload calls it), `Engine/JobRunner.swift` (`JobRequest.maskLayers`), `Engine/EngineWork.swift`, `App/StudioState.swift`
(stored `maskLayers`, computed `strokes`, `edit()` check), `App/StudioState+Screenshots.swift`, tests `MaskTests`,
`CompositorTests`, `StudioStateEditTests`, `JobRunnerTests`.

**Interfaces:**
- `public enum MaskLayer: Equatable, Sendable { case stroke(BrushStroke); case region(RegionMask, erases: Bool);
  public var paints: Bool }`.
- `Mask.render(_ layers: [MaskLayer], size: CGSize) throws -> CGImage` — one byte buffer, CG strokes drawn into it in
  order, regions merged (`max` for paint with `RegionMask.dilation(forLongSide:)`, set 0 for erase without dilation);
  `MaskError.empty` when nothing is left. `Mask.render(_ strokes: [BrushStroke], size:)` stays (maps to layers).
- `JobRequest.maskLayers: [MaskLayer]`; `init(…, strokes: [BrushStroke] = [], maskLayers: [MaskLayer] = [], …)` —
  `maskLayers` wins when non-empty, else strokes map to `.stroke`; `public var strokes: [BrushStroke]` (get-only).
- `StudioState.maskLayers: [MaskLayer]` (`public internal(set)`); `public var strokes: [BrushStroke]` computed; `edit()`
  refuses with the mask message unless `maskLayers.contains(where: \.paints)`; `addStroke` appends `.stroke`.

- [ ] Tests first: strokes-only render is byte-identical to the old `render(strokes:)` on the existing fixtures (keep a
  copy of the old function in the test as the reference); paint region → erase stroke → erase region order; an erase
  region isn't dilated, a paint region is; all erased → `.empty`; a Replace job with one region layer crops around the
  dilated region's bounds and blends; `edit()` with only erasing layers shows the mask message; every existing
  `JobRequest(strokes:)` test passes unchanged.
- [ ] Implement; commit "Let masks hold selected regions".

### Task S6: segment engine protocol and the runner

**Files:** new `Sources/ImagenCore/Segmenting/SegmentEngine.swift`, new `Engine/JobRunner+Select.swift`,
`Engine/JobRunner.swift` (init `segmenter:`, `guarded`), `App/AppServices.swift` (+ `AppServices+Runner.swift`: holds
and passes the segmenter; exposes `select`/`prepareSelection` closures to the studio), `Sources/Imagen/ImagenApp.swift`
(a private stub engine in the app target that throws
`modelMissing`, replaced in S7), tests new `JobRunnerSelectTests`, `JobRunnerFixtures`
(`FakeSegmentEngine`, all `JobRunner(…)` call sites incl. GPU tests), `JobRunnerReleaseTests`, `AppServicesTests`.

**Interfaces:**
- `public struct SegmentImage: Sendable { variant: ModelVariant; modelDirectory: URL; image: CGImage; key: UUID }`;
  `public struct SegmentRequest: Sendable { image: SegmentImage; point: CGPoint }`;
  `public protocol SegmentEngine: Sendable { func prepare(_ image: SegmentImage) async throws;
  func segment(_ request: SegmentRequest) async throws -> RegionMask?; func releaseMemory() async }` (nil: every
  candidate empty).
- `JobRunner.init(…, upscaler: UpscaleEngine, segmenter: SegmentEngine, …)`.
- `public func prepareSelection(image: CGImage, key: UUID) async throws` and
  `public func select(image: CGImage, key: UUID, at point: CGPoint) async throws -> RegionMask?` — both:
  `choosePlan(style: .defaultStyle, task: .select, kind: .select, events: { _ in })`, then the segmenter; errors mapped
  as `improve` maps them (`modelMissing`, `memory`, `selection`, `engine`, `cancelled`).
- `guarded`: `let selecting = selection.kind == .select`; `releaseEngine = held.map { selecting ? !fits(decision) :
  worthReleasing(…) } ?? false`; `releaseOthers = !fits(decision)` frees the upscaler **and** the segmenter (for a
  `.select` plan: the upscaler only).
- `StudioState.Select` typealias (in `StudioState+Types`): `@Sendable (_ image: CGImage, _ key: UUID, _ point: CGPoint?)
  async throws -> RegionMask?` (nil point = warm-up, returns nil); `StudioState.init(…, select: Select? = nil)`;
  `convenience init(runner:history:)` wires it.

- [ ] Tests first (fake segmenter, fake memory): `select` returns the fake's region and passes the image/key/point; a
  missing SAM → `modelMissing` with no segmenter call; FLUX held (`FakeEngine.heldModel` set) and 8 GiB free → FLUX's
  `releaseMemory` **not** called; 3.2 GiB free and FLUX holding 4 GiB → FLUX released, decision again, loads; not enough
  even then → `.memory`; a Replace job that doesn't fit releases the segmenter and the upscaler; an Upscale job that fits
  releases neither; a changed SAM file is hashed before the call; cancel → `.cancelled`; the fake face detector is never
  asked. `AppServices` passes the same segmenter to every rebuilt runner.
- [ ] Implement; commit "Plan clicks through the runner".

### Task S7: Core ML segmenter

**Files:** new `Sources/ImagenEngineCoreML/{CoreMLSegmentEngine,SegmentHost,CoreMLSAMModels,EncoderInput}.swift`,
`Sources/Imagen/ImagenApp.swift` (`CoreMLSegmentEngine(catalog:)`), tests new
`Tests/ImagenEngineCoreMLTests/CoreMLSegmentEngineTests.swift`, `EncoderInputTests.swift`.

**Interfaces:**
- `protocol SAMModels: AnyObject { func encode(_ pixels: CVPixelBuffer) throws -> SAMEmbedding;
  func decode(_ embedding: SAMEmbedding, promptPoint: CGPoint) throws -> (logits: [[Float]], scores: [Float]) }`;
  `struct SAMEmbedding: @unchecked Sendable { let image: MLMultiArray; let s0: MLMultiArray; let s1: MLMultiArray }`.
- `typealias SAMLoader = @Sendable (_ packages: SAMPackages, _ units: SAMComputeUnits) throws -> SAMModels` where
  `struct SAMPackages { encoder, prompt, decoder: URL }` (compiled `.mlmodelc`s) and `SAMComputeUnits` holds one
  `MLComputeUnits` per model (all `.cpuAndNeuralEngine` at first).
- `CoreMLSAMModels: SAMModels` — loads three `MLModel`s; checks names, types and shapes (spec I/O) →
  `CoreMLEngineError.unexpectedModel`; Float16 `MLMultiArray` points/labels; output read through strides; **per-model
  fallback:** a prediction error on model M reloads M with `.cpuOnly`, retries once, keeps it.
- `enum EncoderInput { static func pixelBuffer(_ image: CGImage) throws -> CVPixelBuffer }` — 1024² 32BGRA, sRGB,
  `.high` interpolation, stretched, filled grey 128 first.
- `public struct CoreMLSegmentEngine: SegmentEngine { public init(catalog: ModelCatalog = .bundled) }` over
  `actor SegmentHost(catalog:compile:loader:)`: the upscaler host's gate; packages located by the component's top folders
  (exactly one containing each of `ImageEncoder`, `PromptEncoder`, `MaskDecoder`, else `unexpectedModel`); each
  compiled through its own `CompiledModelCache`, sequentially; keeps `(key: variant + root, models)` and
  `(imageKey, SAMEmbedding)`; `segment` encodes when `imageKey` differs; `Task.checkCancellation()` before encode and
  before decode; returns `RegionMask(point:imageSize:logits:scores:)`; `releaseMemory` drops models and embedding.
  Not installed → `CoreMLEngineError.modelMissing`.

- [ ] Tests first (fake loader/models, fake compile): two clicks on one key encode once; a new key encodes again;
  `prepare` then `segment` encodes once; decoder throwing once on its first prediction → that model reloaded `.cpuOnly`
  (the others stay ANE) and the click succeeds; two concurrent clicks run in order; cancel before decode keeps the
  embedding; `releaseMemory` → next click loads and encodes again; not installed → `isModelMissing`; a component missing
  the `MaskDecoder` package → `unexpectedModel`; the prompt point reaches the fake as (512, 512) for the centre of a
  3000 × 1000 image. `EncoderInput`: a 2 × 1 image (red | blue) gives a 1024² buffer red on the left half, blue on the
  right; a fully transparent image gives (128,128,128); the buffer is 32BGRA. `CoreMLSAMModels`' description check
  against hand-made `MLModelDescription`s is not possible without a model: covered by S12.
- [ ] Implement; `swift build`; commit "Run SAM with Core ML".

### Task S8: subject point

**Files:** new `Sources/ImagenCore/Imaging/SubjectPoint.swift`, tests new `SubjectPointTests`.

**Interfaces:** `public enum SubjectPoint { public static func find(in image: CGImage) async -> CGPoint }` — Vision
`VNGenerateObjectnessBasedSaliencyImageRequest` on-device (`usesCPUOnly` false, no network), the most confident
`salientObjects` box's centre in image pixels (Vision's normalized bottom-left box flipped to top-left), else the image
centre; errors → centre. (Same pattern as `FaceDetector`.)

- [ ] Tests first: a grey 512² image with one bright 100² square at (300, 100) returns a point inside the square (allow
  a skip with a message if Vision returns nothing on the CI runner, as `FaceDetector`'s tests do); a uniform image
  returns the centre; a 1 × 1 image returns (0.5, 0.5).
- [ ] Implement; commit "Find the main subject for Select subject".

### Task S9: studio state

**Files:** new `App/StudioState+Select.swift`, `App/StudioState.swift` (undo stack, open/keep cancel and key), `App/
StudioState+Types.swift` (`MaskTool`, `SelectMode`, `MaskChange`), `App/StudioState+Features.swift` (`canEdit` false
while selecting), `App/StudioState+Text.swift` (copy), `App/EditKeys.swift`, `App/AppSettings.swift` (`maskTool`),
`App/AppServices.swift` (save/restore `maskTool`), tests new `StudioStateSelectTests`, `EditKeysTests`, `SettingsTests`,
`StudioStateEditTests` (undo renames).

**Interfaces:**
- `public enum MaskTool: String, CaseIterable, Sendable { case brush, select }`; `StudioState.maskTool` (didSet: warm-up
  when `.select`, `onMaskToolChange`); `AppSettings.maskTool` (default `.brush`).
- `public enum SelectMode: Sendable { case replace, add, subtract }`.
- `StudioState.select(at point: CGPoint, mode: SelectMode)`; `selectSubject()` (point from an injected
  `subjectPoint: @Sendable (CGImage) async -> CGPoint`, default `SubjectPoint.find`); `nextOutline()`;
  `public private(set) var isSelecting`, `selectMessage: String?`, `crosshair: CGPoint?` (image pixels);
  `moveCrosshair(dx: Int, dy: Int, large: Bool)` (2 % / 10 % of each side, clamped); `selectAtCrosshair(mode:)`;
  `var canSelect: Bool` (edit mode, Replace/Remove, image, `isAvailable(.select)`, nothing running, not selecting);
  `var canNextOutline: Bool`; `var showsSelectBanner: Bool` (`maskTool == .select && !isAvailable(.select) &&
  isAvailable(currentFeature)`).
- `imageKey: UUID` renewed on every successful open; a result whose key differs is dropped; `edit()`/`generate()` cancel
  a warm-up task.
- Undo: `public enum MaskChange { case stroke, selection, clear }`; `maskUndo: [(layers: [MaskLayer], change:
  MaskChange)]` capped at `maskUndoLimit = 100`; `undoMask()`; `var undoMaskTitle: String?` ("Undo Brush Stroke" /
  "Undo Selection" / "Undo Clear"); `clearMask()` pushes; a new open empties the stack.
- `EditKey.selectTool` (`s`/`S`), `EditKeyAction.toggleMaskTool`, `undoStroke` → `undoMask`;
  `UndoState.hasStrokes` → `canUndoMask`, `UndoState.undoTitle`; arrow/Return handling stays in the view (it needs the
  modifiers) but calls `moveCrosshair`/`selectAtCrosshair`.
- Copy (`StudioState+Text`, checked with `design:ux-copy`): `selectLowConfidence` "Not sure about that one. Try Next
  outline, or Shift-click to add more."; `selectNothingFound` "Nothing found there. Try another spot, or use the
  brush."; `selectFailed` "Couldn't select there. Try another spot, or use the brush."; `selectNothingToSubtract`
  "Nothing to take away yet."; `selectPreparing` "Getting click-to-select ready…" (shown after 0.3 s);
  `selectAnnouncement(coverage:)` "Selected about N % of the image." (N rounded, "less than 1 %" under 0.5);
  `unavailableHelp(.select)` "Needs a download: SAM 2.1 Tiny".

- [ ] Tests first (fake `Select` closure returning canned regions, controllable delay): plain click replaces strokes and
  regions; Shift adds a paint region; Option adds an erase region; Option on an empty mask → message, no layer;
  low-score region → message; nil region → "Nothing found" and no layer; a click while one decodes is ignored; clicks
  ignored while a job runs / Improve / not available / Instruct; `canEdit` false while selecting; a result arriving after
  `open(other)` is dropped; `edit()` cancels a warm-up; choosing `.select` with an image warms up once (fake called with
  nil point); Next outline cycles the last region's `chosen` and is undoable; undo stack: stroke/click/clear titles, pops
  in order, capped at 100, emptied on open; crosshair starts at the centre, moves 2 % / 10 %, clamps, Return-select uses
  it; `selectSubject` uses the injected point; `maskTool` saved and restored by `AppServices`; `EditKeys`: `S` →
  `toggleMaskTool` only when brushing would be allowed, ⌘Z → `undoMask` with the right title; `showsSelectBanner` cases.
- [ ] Implement; commit "Add click-to-select to the studio state".

### Task S10: UI

**Files:** `Sources/Imagen/Views/EditToolbar.swift` (tool picker, Select row, `perform` cases), `EditCanvas.swift`
(select gesture, overlay of region previews, crosshair, progress chip, key handling), `StudioView.swift` (banner for
`.select`), `AboutView.swift` (nothing expected: check the copyright row shows), `Sources/Imagen/ImagenApp.swift` (Undo
item uses `undoMaskTitle`), `UndoStatus.swift` if it names strokes.

- Tool picker: Låda Glass segmented `Picker("Tool")` with "Brush" / "Select"; the Select segment greyed via
  `.foregroundStyle(muted)` + help when unavailable but selectable. Brush row as today. Select row: **Select subject**
  (`.lg(.secondary)`, hint "Selects the main subject of the image."), **Next outline** (`.lg(.ghost)`, shown when
  `canNextOutline`, hint "Shows another outline for your last click."), Undo, Clear. No size controls in Select.
- Canvas in Select: `SpatialTapGesture` (no drag); modifiers read from `NSEvent.modifierFlags` at the tap (Shift → add,
  Option → subtract); pointer `NSCursor.crosshair` via `.onContinuousHover` + `pointerStyle` (macOS 15
  `.pointerStyle(.rectSelection)` or an NSCursor push/pop — pick what the SwiftUI docs support for macOS 15, check them);
  arrows/Return/Shift-Return/Option-Return via `.onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow,
  .return])`. `MaskOverlay` draws layers in order: strokes as now, regions via `drawLayer` + `clipToLayer` with
  `region.preview` (`.clear` blend for erasing); previews cached per layer in a small view-side dictionary keyed by layer
  index + `chosen`.
- Accessibility: canvas value "Select tool. Crosshair at 40 % across, 60 % down. Selection covers about 12 % of the
  image." (`maskDescription`); `.accessibilityAction(named: "Select subject")`; after each click
  `AccessibilityNotification.Announcement(selectAnnouncement)`.post(); hints list S, E, [, ], ⌘Z.

- [ ] Build and run (scratch-home copy per CLAUDE.md, SAM hard-linked in): click, Shift-click, Option-click, brush after,
  ⌘Z through each, Next outline, keyboard crosshair, Select subject, the banner without SAM. At 900 px wide both tool
  rows fit; `design:accessibility-review` on the toolbar and canvas; copy with `design:ux-copy`.
- [ ] Commit "Show click-to-select in Replace and Remove".

### Task S11: screenshot state

**Files:** `Sources/ImagenCore/App/ScreenshotScene.swift` (`case select(image: URL, points: [ScreenshotClick])`,
`IMAGEN_SCREENSHOT_POINTS`), `App/StudioState+Screenshots.swift` (stage: Edit, Replace, Select tool, open, then run each
click through `select` in order — not a job, nothing saved), tests `ScreenshotSceneTests`.

**Interfaces:** `public struct ScreenshotClick: Equatable, Sendable { public let x, y: Double /* 0…1 */;
public let mode: SelectMode }`; parse `"0.52,0.40;+0.2,0.8;-0.5,0.5"`; malformed entries skipped; none → one click at
(0.5, 0.5).

- [ ] Tests first: parsing (prefixes, spaces, out-of-range clamped to 0…1, malformed skipped, default); staging calls the
  fake `Select` with pixel points in order and modes, starts no job, and leaves `maskTool == .select`.
- [ ] Screenshot `docs/screenshots/select.png` with the README lighthouse (scratch home, SAM and FLUX hard-linked, a copy
  of the binary under another name, `IMAGEN_FORCED_TIER` if needed, `screencapture -o -l <id>`, `defaults delete <copy
  name>` afterwards); LOOK at it; commit "Add a screenshot state for click-to-select".

### Task S12: opt-in ANE tests and the measured peak

**Files:** new `Tests/ImagenEngineCoreMLTests/SelectGPUTests.swift`, new `Tests/ImagenEngineCoreMLTests/ModelRootLink.swift`
(the hard-link helper moved out of `UpscaleGPUTests`, which then uses it), `Resources/catalog.json` (peak, only if the
measurement says so), the spec (measured numbers).

Opt-in: `IMAGEN_MLX_TESTS=1 swift test --filter SelectGPUTests`. `setUp` skips unless the SAM variant is `.installed`
under `IMAGEN_MODELS_ROOT` (default `ModelStore.defaultRoot`); links it into a temp root. Optional
`IMAGEN_CHECK_SOURCE` + `IMAGEN_CHECK_POINT` (`x,y` fractions) and `IMAGEN_CHECK_OUTPUT` (results as `s-<case>.png`:
overlay of the mask on the image).

- [ ] `testShapes`: a generated 1024 × 640 image (grey noise background, a red disc r = 120 at (300, 300), a blue
  rectangle 260 × 160 at (700, 380)) through `JobRunner.select` with the real engine: clicking each gives IoU ≥ 0.9
  with its shape (after dilation removed: compare the undilated raster), best score ≥ 0.8; prints times (first click
  incl. load, then warm).
- [ ] `testEmbeddingReused`: two clicks on one key — the second ≤ 0.2 s and, via a counting `SAMLoader` wrapper, one
  encode.
- [ ] `testCompiledCacheReused`: a second engine instance compiles nothing (counting compile wrapper) and its first click
  finishes in < 2 s.
- [ ] `testCPUMatchesNeuralEngine`: the same click with a loader forced to `.cpuOnly` gives scores within 0.02 and mask
  IoU ≥ 0.98.
- [ ] `testSparseEmbeddingShape`: assert the prompt encoder's `sparse_embeddings` shape is [1, 2, 256] for one
  point (confirms the spec's N + 1 reading).
- [ ] `testPeak`: a 4000 × 3000 generated image: prepare + 10 clicks; read `ledger_phys_footprint_peak` after; run alone
  three times (`--filter SelectGPUTests/testPeak`). If the highest exceeds 429,496,730, set the catalog peak to highest ×
  1.25 rounded up to a MiB and update `ModelCatalogSegmenterTests`; record the numbers in the spec.
- [ ] With `IMAGEN_CHECK_SOURCE` = the README lighthouse and the tower point: LOOK at `s-lighthouse.png`. Commit "Check
  click-to-select on the Neural Engine".

### Task S13: docs and end-to-end check

**Files:** `README.md` (Features; How to → "Select an object with a click"; Settings → Models mentions SAM; Screenshots
grid + caption; Acknowledgements: SAM 2 by Meta, Apache-2.0, Core ML conversion by Apple, licence link; Roadmap:
click-to-select done; Tests: the GPU commands), `CHANGELOG.md` (Unreleased: "Click to select"), `CLAUDE.md` (what this
is; Layout: `Segmenting/`, `MaskLayer`, `SubjectPoint`, `CoreMLSegmentEngine`/`SegmentHost`/`CoreMLSAMModels`;
Architecture rules: the segmenter engine, `select` is not a job, mask layers and mapping/dilation, the guard rule for
`.select`, per-package compiled sidecars; screenshot state `select` + `IMAGEN_SCREENSHOT_POINTS`; GPU commands;
milestones: click-to-select done), `SECURITY.md` (Core ML packages as pinned plain files; nothing new on the network;
the image and embeddings stay in memory), `docs/superpowers/specs/2026-12-21-imagen-design.md` (M2 line).
`.claude-standards`' SEC-3P-1 waiver still holds (no new host).

- [ ] GPU end to end through `StudioState` (opt-in, new `Tests/ImagenEngineMLXTests/SelectRemoveGPUTests.swift`, needs
  FLUX and SAM installed): open the README lighthouse, Select tool, click the tower, Remove; then click the sky,
  Option-click the tower, Replace "a stormy sky"; outputs `s-remove.png`, `s-replace.png`; LOOK and report.
- [ ] `scripts/release.sh --dry-run` still passes (nothing new to bundle).
- [ ] `swift test`, `swiftlint` if installed, `/code-review high` (plus `/security-review`: new Core ML inputs, the
  compiled-cache change) before anything leaves the machine; commit "Document click-to-select".
