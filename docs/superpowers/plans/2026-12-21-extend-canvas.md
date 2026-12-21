# Extend canvas: plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** a 4th edit action, **Extend**, grows the opened image to a layout preset (Wider 16:9, Taller 9:16, Square,
Zoom out) and draws the new area around it, keeping the original's pixels exactly.

**Architecture:** `ImagenCore` decides the layout, the work canvas and the mask, and pastes the original back at full
resolution; the engine runs the package's `Flux2MaskedInpaintingChain` with the work source as the I2I reference (the
outpainting chain's recipe without its multiple-of-32 placement limit). Zoom out is two passes (sides, then top and
bottom). The memory guard judges a new work kind `.extend` with measured peaks. The UI never names a model.

**Tech Stack:** Swift 6 tools / Swift 5 mode, SwiftUI, flux-2-swift-mlx 3.2.0 (exact), Låda Glass.

**Spec:** `docs/superpowers/specs/2026-12-21-extend-canvas-design.md` (rulings, spike numbers, decisions, edge
cases). Binding numbers below come from it.

## Global Constraints

- The studio never asks the user to pick a model; `ModelSelector` picks, `ImageEngine` runs. `PackagePipeline` is the
  only file that calls the package. Never let the package download. `compositeOnOriginal: true` on the masked chain.
  No `upsamplePrompt`, no VLM.
- Recipe (spike): grey-noise canvas (mean 128, σ 32, seeded), mask 255 strips / 0 keep / 32-work-px linear ramp
  inside the keep on growing sides only (at most half the keep's side), `referenceImages: [workSource]`,
  `useImageAsReference: false`, strength 1, `maxPixels` = canvas area, the variant's default steps (4), guidance 1.
- Work size: the work canvas's long side ≤ `WorkSizes.maxSide(tier, .extend)` = 768 / 1024 / 1024 / 1536
  (small → xlarge), every style; sides multiples of 32; short side ≥ 256 (scaled up if needed); never scaled above
  the original's scale otherwise. Final = work canvas ÷ k, capped at 100 MP (`ImageLoader.defaultMaxPixels`).
- Finish: the model's canvas scaled to the final size, the original blended over the ramp scaled by 1/k; pixels inside
  the ramp byte-identical to the original.
- Zoom out = two passes under one memory-guard plan (pass 1 left/right on the original's work copy, pass 2 top/bottom
  on pass 1's raw output), one paste-back at the end. Every other preset is one pass.
- Catalog `extend` peaks (bytes): q4 512 8,871,248,784 · 768 12,207,981,504 · 1024 17,849,796,456 · 1536
  33,689,846,792; q8 512 10,351,740,512 · 768 13,180,257,840 · 1024 17,849,796,456 · 1536 33,689,682,904; bf16 512
  14,248,221,152 · 768 16,627,800,592 · 1024 21,261,917,816 · 1536 33,689,863,152. Every variant's `tasks` gains
  `extend`.
- Prompt: empty → `One continuous, seamless image of the same scene, with consistent lighting, perspective, colours
  and style throughout`; text → `<text>, one continuous seamless image, consistent lighting, perspective and colours`.
  No style look appended; the Style menu is hidden for Extend.
- Content limits as for other edits, before anything loads (`JobRunner.checkLimits`, unchanged rule).
- Untrusted files through `ImageLoader` only. Raw values (`ImageTask.extend`, `ExtendLayout`) are stored: never rename.
- Låda Glass components; keyboard accessible; 900 × 600 minimum window without clipping; 24-hour times.
- No AI attribution anywhere; CHANGELOG "Unreleased" lines for user-visible changes; README how-tos and screenshots.
  Version bump only when pushing (not part of this plan).

## Review Focus

1. Geometry at the edges: 64 px images, 10:1 panoramas, 1023 × 1024 (Square must be disabled: < 2 % growth),
   100 MP photos zoomed out (cap), sources not multiples of 32, odd offsets → no crash, no off-by-one strip, the
   final aspect within 32 work px of the preset.
2. The keep interior is byte-identical to the original in the saved PNG (tested on CPU with a fake engine and on GPU).
3. Two-pass Zoom out: cancel between passes saves nothing; progress never goes backwards; the second pass gets the
   first's raw output, not a pasted-back image.
4. The guard judges `.extend` (not `.replace`) and steps down / refuses as for other kinds; `.largestMeasured` note.
5. Empty prompt allowed for Extend only; Replace and Instruct still need text; a face + refused words still refuses.
6. History: an `extend` item round-trips; items from before the change still decode.

---

### Task E1: core types, catalog and selection

**Files:** `Sources/ImagenCore/Profiles/Profile.swift` (`ImageTask.extend`, `WorkKind.extend`),
`Selection/FeatureAvailability.swift` (`AppFeature.extend`, "Extend", `editsImages`), `Selection/ModelSelector.swift`
(`WorkSizes.maxSide` for `.extend`), `Resources/catalog.json` (tasks + peaks), `Catalog/ModelTable.swift` (if the
features text needs it), `App/StudioState+Text.swift` (greyed-out message for Extend), tests in
`ModelCatalogTests`, `ModelSelectorTests`, `FeatureAvailabilityTests`, `ModelTableTests`, `HistoryStoreTests`.

**Interfaces:** `ImageTask.extend.workKind == .extend`; `AppFeature(task: .extend) == .extend`;
`WorkSizes.maxSide(tier:kind: .extend, style:)` → 768 / 1024 / 1024 / 1536 for every style.

- [ ] Tests first: the bundled catalog lists `extend` for all three variants with the 12 peaks above; the selector
  gives the sizes above (a lettering style too); Extend is greyed out with `.noModel(recommended:)` when no installed
  variant lists the task (catalog fixture without it) and available otherwise; Settings → Models rows list "Extend";
  a `HistoryItem` with task `extend` round-trips and a legacy history still decodes.
- [ ] Implement; `swift test`; commit "Add the Extend task, work kind and peaks".

### Task E2: layouts and geometry

**Files:** new `Sources/ImagenCore/Imaging/ExtendLayout.swift` (`ExtendLayout`, `ExtendGeometry`), new
`Tests/ImagenCoreTests/ExtendGeometryTests.swift`.

**Interfaces:**
- `public enum ExtendLayout: String, CaseIterable, Sendable { case wider, taller, square, zoomOut }` with
  `displayName` ("Wider 16:9", "Taller 9:16", "Square", "Zoom out").
- `public enum ExtendUnavailable: Equatable, Sendable { case alreadyThatShape, imageTooThin, imageTooSmall }`.
- `public struct ExtendGeometry: Equatable, Sendable` with `finalSize: CGSize`, `originalRect: CGRect` (in the final
  canvas), `scale: Double` (k), `workCanvas: CGSize`, `workSourceRect: CGRect` (integral), `passes: [ExtendPass]`
  (each: `canvas`, `sourceRect`, `growing: Set<ExtendEdge>` with `ExtendEdge` top/bottom/left/right), `ramp: Int` (32).
- `public static func plan(source: CGSize, layout: ExtendLayout, side: Int) -> Result<ExtendGeometry,
  ExtendUnavailable>`; `public static func availability(source: CGSize, side: Int) -> [ExtendLayout:
  ExtendUnavailable?]` (what the studio shows; uses the tier's side).

- [ ] Tests first (table-driven): 1024² → Wider 1024 × 576 work / final ≈ 1820 × 1024 with the original centred;
  Taller and Square on 16:9 and 9:16 sources; Wider disabled on 1920 × 1080 and on 2000 × 1000
  (`alreadyThatShape`), Square disabled on 1024² and 1023 × 1024; Zoom out on 1024² at 1024 → work 1024², source
  672-ish, two passes (left/right then top/bottom); 10:1 panorama → Taller `imageTooThin`, Square and Zoom out
  enabled; 64 × 64 → work short side 256; 100 MP 4:3 zoomed out → final capped at 100 MP; 1001 × 777 → integral
  rects, work sides multiples of 32 ≤ side, |final aspect − preset| ≤ 32 work px; the work source never larger than
  the work canvas; every strip ≥ 1 px on growing sides and 0 on others.
- [ ] Implement; `swift test`; commit "Plan the Extend canvas geometry".

### Task E3: canvas, mask and paste-back

**Files:** new `Sources/ImagenCore/Imaging/ExtendCanvas.swift`, new `Tests/ImagenCoreTests/ExtendCanvasTests.swift`
(reuse `ImageFixtures`).

**Interfaces:**
- `static func canvas(for pass: ExtendPass, source: CGImage, seed: UInt64) -> CGImage?` (noise + source),
- `static func mask(for pass: ExtendPass, ramp: Int) -> CGImage?` (8-bit grey),
- `static func finish(original: CGImage, generated: CGImage, geometry: ExtendGeometry) throws -> CGImage`
  (throws `CompositeError.failed`).

- [ ] Tests first: canvas pixels inside the source rect equal the scaled source; strips are grey noise with mean
  ≈ 128 and the same seed gives the same canvas; mask = 255 in strips, 0 in the keep interior, a monotonic ramp of
  `ramp` px only on growing sides, ramp ≤ half the keep; `finish` returns `finalSize`, the original's pixels inside
  the ramp byte-identical, the strips come from `generated`, and the ramp blends between the two; a 100 MP-capped
  geometry scales the original too.
- [ ] Implement (vImage / CoreGraphics like `Compositor`, off the main actor via `JobRunner.offActor`); commit
  "Build the Extend canvas and paste the original back".

### Task E4: jobs

**Files:** `Sources/ImagenCore/Engine/{JobRunner,ImageEngine}.swift`, `Profiles/ProfilePreset.swift`,
`History/HistoryStore.swift` (nothing new expected beyond the task), tests: new
`Tests/ImagenCoreTests/JobRunnerExtendTests.swift`, `ProfilePresetTests`, `JobRunnerMemoryTests`, `ContentLimits`
cases in `JobRunnerTests` (fixtures in `JobRunnerFixtures`).

**Interfaces:**
- `JobRequest.layout: ExtendLayout?` (Extend only); `EngineInput.extend(canvas: CGImage, mask: CGImage,
  reference: CGImage)`.
- `ProfilePreset.styledPrompt(_:style:task: .extend…)` returns the neutral prompt for empty text and
  `<text>, <continuity suffix>` otherwise (no style look); length limit as today.
- `EditInput` gains the extend case: geometry from `ExtendGeometry.plan` at `plan.side` (an unavailable layout throws
  a new `JobError.layoutUnavailable(ExtendUnavailable)`); `EngineWork` gains an ordered list of runs so Zoom out
  makes two `EngineRequest`s (pass 2's canvas is built from pass 1's raw output), progress mapped 0–0.5–1.
- PNG metadata `layout`; history prompt = the user's text.

- [ ] Tests first (fake engine recording requests): Wider makes one request of the work size with an `.extend` input
  whose reference is the work source and whose mask/canvas match the geometry; Zoom out makes two in order and the
  second canvas contains the first's output; the saved PNG has the final size with the original's interior
  byte-identical; the guard is asked for `.extend` peaks and steps down; empty prompt runs for Extend and still
  fails for Replace/Instruct; refused words + a face in the source → `contentRefused` before the engine is called;
  cancel during pass 1 or between passes → `JobError.cancelled`, no PNG, no history item; layout unavailable at the
  stepped-down side → `layoutUnavailable`.
- [ ] Implement; error copy in `StudioState+Text` ("This layout doesn't fit this image."); commit "Run Extend jobs".

### Task E5: engine

**Files:** `Sources/ImagenEngineMLX/{PipelineDriving,PipelineHost,MLXImageEngine}.swift`, tests
`Tests/ImagenEngineMLXTests/PipelineHostTests.swift` (fake pipeline), new opt-in
`Tests/ImagenEngineMLXTests/ExtendGPUTests.swift`.

**Interfaces:** `PipelineDriving.extend(_ generation: Generation, canvas: CGImage, mask: CGImage, reference: CGImage,
progress:) async throws -> CGImage`; `PackagePipeline.extend` = `Flux2MaskedInpaintingChain(pipeline:prompt:image:
canvas mask: mask referenceImages: [reference] useImageAsReference: false steps: guidance: 1 seed: strength: 1.0
compositeOnOriginal: true intent: .replace maxPixels: canvas.width × canvas.height onProgress:)`.

- [ ] Tests first (fake): the host routes `.extend` to `extend` with the sizes checked (`inputSizeMismatch` when the
  canvas or mask isn't the request's size); cancel unloads as for inpaint; one job at a time with Improve.
- [ ] GPU (opt-in `IMAGEN_MLX_TESTS=1`, `IMAGEN_MODELS_ROOT` honoured, skipped when the variant isn't installed):
  through `JobRunner` with the real engine, the tier's variant at its edit size: Wider and Zoom out on the photo named
  by `IMAGEN_CHECK_SOURCE` (skipped when unset; the spike used `~/Pictures/imagen-m1-check/source-bench.png`), assert the final size and the
  byte-identical keep interior, write `~/Pictures/imagen-m1-check/extend/x-<layout>-<variant>.png`. LOOK at both and
  report echoes or edges.
- [ ] `swift test` (and the GPU test once); commit "Run Extend on the GPU".

### Task E6: studio state

**Files:** `Sources/ImagenCore/App/StudioState.swift`, `StudioState+Text.swift`, `StudioState+Features.swift`,
`EditKeys.swift` (⌘Z does nothing for Extend: no strokes), tests `StudioStateEditTests`,
`StudioStateAvailabilityTests`, `EditKeysTests`.

**Interfaces:** `StudioState.extendLayout: ExtendLayout?` (the first enabled one when an image opens or the tier
changes); `StudioState.extendLayouts: [(layout: ExtendLayout, unavailable: ExtendUnavailable?)]`;
`canEdit` for Extend = image + enabled layout + feature available (text optional); `edit()` sends
`JobRequest(task: .extend, prompt: editPrompt, source:, layout:)`, shown prompt = the text or "Extended to 16:9";
`extendNote` = "Made at W × H, then scaled to your image." (and the cap note); `previewSize` for the canvas outline.

- [ ] Tests first: switching to Extend keeps the prompt and drops nothing; layouts' availability for square / 16:9 /
  panorama sources; disabled layout can't be chosen; Extend with empty text starts a job with the layout; the result
  shows like other edits and "keep" makes it the new source (layouts recomputed); history thumbnail label for an
  empty prompt; FeatureBanner text for Extend.
- [ ] Implement; commit "Add Extend to the studio state".

### Task E7: UI and screenshot state

**Files:** `Sources/Imagen/Views/EditToolbar.swift` (4th segment, layout buttons, placeholder, button title/hint,
Style menu hidden), `EditCanvas.swift` (dashed outline + hatched new area + accessibility label),
`HistoryStrip.swift` (label for empty prompt), `Sources/ImagenCore/App/ScreenshotScene.swift` (+ `extend` case,
`IMAGEN_SCREENSHOT_LAYOUT`), `StudioState+Screenshots.swift`, tests `ScreenshotSceneTests`.

- [ ] Tests first: `ScreenshotScene.from` parses `extend` (image required, layout default `wider`, bad raw value →
  default), and staging puts Edit + Extend + the layout on the studio without starting a job.
- [ ] Views with Låda Glass components (segmented picker, `.lg` buttons with SF Symbols `rectangle.ratio.16.to.9`,
  `rectangle.ratio.9.to.16`, `square`, `arrow.up.left.and.arrow.down.right`, each with a text label); copy checked
  with `design:ux-copy`; keyboard: Tab through layouts, Space selects, ⌘↩ runs.
- [ ] Screenshot `docs/screenshots/extend.png` (scratch-home copy of the binary as CLAUDE.md says, `screencapture -o
  -l`), LOOK at it at 900 px wide too; `design:accessibility-review` on the Extend toolbar; commit "Show Extend in the
  edit toolbar".

### Task E8: docs and end-to-end check

**Files:** `README.md` (Features; How to → "Extend an image" with the layouts, the optional description, what to
expect: borders repeat, press Extend again for another try; Screenshots grid + caption; Roadmap: Extend done; Tests:
the GPU test command), `CHANGELOG.md` (Unreleased: "Extend"), `CLAUDE.md` (what this is; Layout: new files; the
Architecture rules' Extend recipe, two-pass Zoom out, work sizes and `.extend` kind; screenshot state `extend`; GPU
test command; milestones: Extend in M2 done), `docs/superpowers/specs/2026-12-21-imagen-design.md` (M2 line notes
Extend), `SECURITY.md` only if its threat model lists the edit features or inputs (Extend adds no input type and
no network traffic).

- [ ] GPU end to end through `StudioState` (opt-in, like `StudioGPUTests`): open the bench photo, Extend Wider with
  an empty prompt, keep the result, Extend Taller on it; LOOK and report.
- [ ] `swift test`, `swiftlint` if installed, `/code-review high` before anything leaves the machine; commit
  "Document Extend".
