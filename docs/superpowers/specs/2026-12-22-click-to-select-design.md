# Click-to-select (M2): design

Date: 2026-12-22 · Status: written while the owner was away, who asked for no questions: every product call below is
marked **Ruling** with its reason, open for review.
Spike: `.superpowers/sdd/m2-upscale/spike-upscale-select.md` part B (Apple M5 Pro, 64 GiB, macOS 27.2.1). The files
and model descriptions below were checked again on 2026-12-22 (downloaded to a scratch folder, hashed, compiled with
`xcrun coremlcompiler`, metadata read).

## Intent

Painting a mask over a lamp post with a 40-px brush is slow and sloppy. In Replace and Remove the user clicks the
lamp post and its outline appears as the mask, ready to replace or remove. Shift-click adds another object,
Option-click takes the object under the pointer away, the brush still refines, ⌘Z undoes. Like Upscale the model runs
on the Neural Engine, beside FLUX, and the user never picks it: it is one more catalog model, downloaded from Settings →
Models or the banner.

## Goals

- A **Select** tool beside the brush in Replace and Remove: click = new selection, Shift-click = add an object,
  Option-click = take an object away; the result is the same mask the brush makes, and the existing Replace/Remove
  pipeline runs unchanged on it.
- Interactive: the opened image is encoded once (~0.1 s warm), each click is decoded in ~0.05 s.
- ⌘Z undoes clicks, strokes and Clear alike; a selection that picked the wrong part can be switched to another outline.
- Without the model the Select tool is greyed out and choosing it shows the standard banner with Download.
- A keyboard path (crosshair + Return) and a one-button "Select subject" for people who can't point precisely.

## Non-goals

- Multi-point prompts for one object (SAM's positive/negative refinement of a single mask), boxes, scribbles.
- Selecting in Instruct, Extend, Upscale or Create; selecting in history thumbnails; saving masks.
- Video, tracking, SAM 2.1 Small/Base+/Large, choosing the model, Core ML on the GPU.
- Vision's zero-download foreground-instance mask as a fallback (see Approaches).
- Text prompts ("select the dog"): that needs a grounding model; later.

## Approaches considered

| | Approach | Trade-off |
|---|---|---|
| **A (picked)** | **SAM 2.1 Tiny on Core ML** (`apple/coreml-sam2.1-tiny`), each click an independent one-point prompt; the app unions (Shift) or subtracts (Option) the resulting outlines as mask layers | 80 MB download. Any object, part or background region (sky, sea, a sign on a wall). Clicks compose like brush strokes, so undo and refining need no hidden state. One decode per click. |
| B | SAM 2.1 Tiny with one growing multi-point prompt (positive Shift points, negative Option points), re-decoded on every click | SAM's own refinement, but a negative point changes every object's outline, the model takes ≤ 14 points (sparse tokens 2…15, see below), and mixing it with brush strokes needs the prompt and the strokes kept in order. More state for a small gain the brush already gives. |
| C | Vision `VNGenerateForegroundInstanceMaskRequest` (no download), SAM when installed | Zero download, but only salient foreground instances: clicks on rocks, sea and sky hit "no instance" (spike). Two behaviours for one tool; the banner already handles "not installed". |

**Ruling: A.** Reason: it covers the real Replace/Remove cases (background regions included), it keeps the mask a list of
layers like today's strokes (undo = drop the last change), and it never feeds the model more than one point, the shape
the spike measured. B's refinement is left to the brush and to **Next outline** (SAM's three candidates).

## Spike facts this design relies on (re-checked 2026-12-22)

- Repo `apple/coreml-sam2.1-tiny` @ `39ae0a8a83e5e6cd196e804bf7cccc5f8171f306` (lastModified 2024-10-01), ungated,
  card licence `apache-2.0`, no LICENSE file in the repo; upstream `facebookresearch/sam2` is Apache-2.0 (LICENSE at
  `0c5f8c54321b08c451d7680e12892f8017f819ca`, no NOTICE file). The repo also holds `.DS_Store`, `.gitattributes`,
  `README.md`: not downloaded.
- **The packages are plain folders, not zips**: nine files, which the existing per-file downloader already handles
  (paths with folders, as the VAE's `vae/config.json`). `model.mlmodel` and `weight.bin` are LFS (their oid is the
  SHA-256); `Manifest.json` is a plain blob (hashed locally). All nine re-downloaded and hashed 2026-12-22: identical
  to the spike.

  | File | Bytes | SHA-256 |
  |---|---|---|
  | `SAM2_1TinyImageEncoderFLOAT16.mlpackage/Manifest.json` | 617 | `dd72aa75e3f2f92d0653696bf4d8350d87690d92b116b34912fe640f2b116e08` |
  | `SAM2_1TinyImageEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/model.mlmodel` | 154,372 | `6cbc50301ee3ff4a9366083f9647e1f06762759542d8dd0fac394ebc3682cce7` |
  | `SAM2_1TinyImageEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/weights/weight.bin` | 67,069,504 | `eab96eb8ff35720c79eedc0cac2a4ef32d685f9c994c39736027078528c48a97` |
  | `SAM2_1TinyPromptEncoderFLOAT16.mlpackage/Manifest.json` | 617 | `0c0f9b80f0445017dac52f81e93aeb50b9c2c9918708c882df4a65671fda2bd4` |
  | `SAM2_1TinyPromptEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/model.mlmodel` | 20,618 | `3a83c167d8bd63e80f86349a78c2ab0527ce97eca1f848a4ce57fe5351241fa3` |
  | `SAM2_1TinyPromptEncoderFLOAT16.mlpackage/Data/com.apple.CoreML/weights/weight.bin` | 2,101,056 | `af466cf28ef8838f409c2bfd8cc0049b9efbf9db335d60a57dbfc5160af883f2` |
  | `SAM2_1TinyMaskDecoderFLOAT16.mlpackage/Manifest.json` | 617 | `dc6121b61ac560498080d55f9d5fb293cdb305f942a85adb5b71dc8e9d14a8aa` |
  | `SAM2_1TinyMaskDecoderFLOAT16.mlpackage/Data/com.apple.CoreML/model.mlmodel` | 75,167 | `4601f302d4c6936e15de3a22089c2afe1fa009ef703f82147ff829b4be677577` |
  | `SAM2_1TinyMaskDecoderFLOAT16.mlpackage/Data/com.apple.CoreML/weights/weight.bin` | 10,222,400 | `f5a8635981199fa1199007ed6798c61a326288548b74553b3c2ddb932fcdc8de` |

  Total **79,644,968 bytes** (shown "80 MB"). Compiled, the three `.mlmodelc` folders take ~76 MB more.
- Model I/O (compiled metadata, coremltools 7.2, ML Program spec 8, macOS 14+):
  - Image encoder: in `image` Image (Color 1024 × 1024); out `image_embedding` Float16 [1, 256, 64, 64], `feats_s0`
    [1, 32, 256, 256], `feats_s1` [1, 64, 128, 128].
  - Prompt encoder: in `points` Float16 [1, N, 2] and `labels` Float16 [1, N], N ∈ 1…16 (shape range); out
    `sparse_embeddings` (shape not fixed in the metadata; [1, N + 1, 256] by SAM 2's code, which adds one padding point
    when there is no box — inferred from the decoder's enumerated shapes, confirmed by the plan's GPU test) and `dense_embeddings`
    [1, 256, 64, 64]. Points are in the **1024 × 1024 stretched frame**, top-left origin; label 1 = object.
  - Mask decoder: in `image_embedding`, `sparse_embedding` (note: singular; enumerated shapes [1, 2…15, 256]),
    `dense_embedding`, `feats_s0`, `feats_s1`; out `low_res_masks` Float16 [1, 3, 256, 256] logits (three
    candidates) and `scores` Float16 [1, 3].
- The encoder input is the image **stretched** to 1024² (sam2-studio does the same; no letterbox).
- ANE timings: load (3 compiles + ANE plan) 4.7–7.1 s cold; encode 0.15 s first, 0.10–0.12 s warm; prompt + decode
  0.04–0.06 s. Peak footprint ~255 MB on the ANE.
- **The mask decoder fails on the GPU** (`.cpuAndGPU`/`.all`: "Error in building plan." at the first prediction);
  `.cpuAndNeuralEngine` and `.cpuOnly` give identical scores.
- Quality (one click): tower 0.89 (clean), rock 0.39 (one face only: the part/whole ambiguity), sea 0.98, sky 0.99
  with a few one-pixel specks at the far edge.

## Design

### Catalog: a third engine (Ruling: one component, nine plain files)

- `ModelEngine.coreMLSegmenter` (raw `coreml-segmenter`): quantizations `[.fp16]`, roles `[.segmenter]` (new
  `ComponentRole.segmenter`). The catalog rule written for the upscaler ("steps exactly 1, exactly one component")
  becomes the rule for every Core ML engine (`ModelEngine.isCoreML`).
- `ImageTask.select` (raw `select`): `engine` `.coreMLSegmenter`, `workKind` `.select`. `WorkKind.select` (raw
  `select`) is sizeless like `improve` and `upscale` (`isSizeless`, one peak at side 0, `WorkSizes.maxSide` 0).
  **Ruling:** `select` is an `ImageTask` (the catalog's `tasks` lists tasks, and `ModelSelector`/`FeatureAvailability`
  key on them), but not a job: `JobRunner.run` refuses a `.select` request with `JobError.unsupportedTask(.select)`, and
  it is never an `editTask` (the picker has no segment for it).
- Component `segmenter-sam2-1-tiny`: role `segmenter`, repo `apple/coreml-sam2.1-tiny`, revision
  `39ae0a8a83e5e6cd196e804bf7cccc5f8171f306`, installPath `segmenters/sam2-1-tiny`, the nine files above as plain
  `files` (no `unpack`).
- Variant `sam2-1-tiny`: displayName `SAM 2.1 Tiny`, engine `coreml-segmenter`, quantization `fp16`, licence
  `Apache-2.0`, licenceURL `https://github.com/facebookresearch/sam2/blob/0c5f8c54321b08c451d7680e12892f8017f819ca/LICENSE`,
  copyright `© Meta Platforms, Inc. and affiliates`, componentIDs `[segmenter-sam2-1-tiny]`, peaks
  `[{select, 0, 536870912}]` (provisional, see Memory), defaultSteps 1, tasks `[select]`. Listed last.
- **Ruling: plain files, no zip, no new download code.** Reason: that is how the repo stores them; the downloader,
  marker stamps and `ModelCheck` already handle per-file pins in subfolders, and nothing needs extracting. The archive
  path (`unpack`) stays for the upscaler only.
- Disk check before a download: a file under a `*.mlpackage/` folder counts once more (its compiled copy), as an
  archive's inner files already count twice. For SAM: 79.6 MB + 79.6 MB + the 1 GiB margin.

### Selection, availability, Settings

- `ModelSelector`'s other-engine branch already picks by `task.engine`; nothing new. `AppFeature.select` (raw `select`,
  display name **"Click to select"**, task `.select`, `editsImages` → Settings says "Editing images").
- Settings → Models row: features "Click to select", size "80 MB", recommended memory "16 GB", **Recommended** on every
  supported tier (the generic non-FLUX rule the upscaler added). No "Needs more memory", no account.
- Banner text: "Click to select needs a selection model. Download SAM 2.1 Tiny, 80 MB, recommended for this Mac, to turn
  it on." (`unavailableMessage`'s model kind: "a selection model").
- About lists it with its licence link and the copyright line (the upscaler's row code). README Acknowledgements:
  SAM 2 (Meta), Apache-2.0, converted to Core ML by Apple.

### Compiled models (Ruling: one sidecar per package)

`CompiledModelCache` keeps one `.mlmodelc` per `.mlpackage` beside it, but its sidecar is today one fixed name per
component (`.imagen-compiled`), which three packages would overwrite. The sidecar becomes
`.imagen-compiled-<package base name>` (`.imagen-compiled-SAM2_1TinyImageEncoderFLOAT16`), for every package, the
upscaler's too; a legacy `.imagen-compiled` file is deleted when found, so the upscaler recompiles once (~3 s, the app
is unreleased). Source stamps are already filtered by the package folder. The temp-folder sweep (`.imagen-compile-*`)
stays per component; the segment host compiles its three packages one after another, never at once.

### Engine (`ImagenEngineCoreML`, the only Core ML code)

- `ImagenCore/Segmenting/SegmentEngine.swift`:
  - `SegmentImage { variant, modelDirectory, image: CGImage, key: UUID }` — `key` identifies one opened image (the studio
    makes a new one per open); the engine keeps the embedding of the latest key only.
  - `SegmentRequest { image: SegmentImage, point: CGPoint }` — image pixels, top-left origin.
  - `protocol SegmentEngine: Sendable { func prepare(_ image: SegmentImage) async throws; func segment(_ request:
    SegmentRequest) async throws -> RegionMask; func releaseMemory() async }`. `prepare` loads the models and encodes
    (a warm-up); `segment` encodes first when the key isn't the cached one.
- `CoreMLSegmentEngine` over an actor `SegmentHost` (the upscaler's pattern): one call at a time in arrival order; keeps
  the three loaded models for one variant and models folder, and one embedding `(key, image_embedding, feats_s0,
  feats_s1)` (~5.5 MB of Float16); `releaseMemory` drops both. Packages found by name in the component's files: exactly
  one top folder containing `ImageEncoder`, `PromptEncoder`, `MaskDecoder` each, else `unexpectedModel`.
- `SAMModels` protocol (`encode(_ pixels: CVPixelBuffer) throws -> SAMEmbedding`, `decode(_ embedding:, point:
  CGPoint) throws -> SAMDecoded`), `CoreMLSAMModels` the real one; fakes in tests. Load checks each model's description
  against the names, types and shapes above (`unexpectedModel` otherwise).
- Compute units: `.cpuAndNeuralEngine` for all three; **per model**, the first prediction error reloads that model with
  `.cpuOnly`, retries once and keeps the CPU (the upscaler's `FallbackTileModel` rule). Never `.cpuAndGPU`/`.all`.
- Encoder input (**Ruling: the app draws it**, not Core ML's `cropAndScale`): the image is drawn stretched into a 1024²
  32BGRA `CVPixelBuffer`, sRGB, high interpolation, over opaque mid-grey (128) where it is transparent. Reason: one
  colour conversion and alpha rule the app controls and tests; mid-grey biases neither dark nor light objects.
- Prompt: `points` [[x × 1024 / W, y × 1024 / H]], `labels` [[1]], as Float16 `MLMultiArray`s; decoder fed the
  prompt encoder's `sparse_embeddings` as `sparse_embedding`. Output read through its strides (Float16 → Float).
- Cancellation: checked before the encode and between encode and decode; a cancelled call returns nothing and keeps the
  models and a finished embedding.

### Runner

`JobRunner` takes `segmenter: SegmentEngine` (explicit, like `upscaler`) and gains, in `JobRunner+Select.swift`:
`prepareSelection(image:key:)` and `select(image:key:at:)`. Each runs `choosePlan(task: .select, kind: .select)` (model
selection among installed variants, the memory guard on the sizeless peak, a hash of changed files with no events), then
the segmenter. No content limits: there is no text, and nothing is made or saved (Ruling, confirmed against the rules:
`ContentLimits` judge a job's text, with faces only deciding sexual/nude text; the Replace/Remove job that uses the mask
is checked as it is today, face rule included). Errors map like Improve's (`modelMissing`, `memory`, `engine`).

**Memory guard (Ruling): a selection never evicts FLUX's kept model unless it must.** Today `guarded` frees FLUX's held
model whenever the decision doesn't reuse it, which for Upscale is fine but for a click would throw away a multi-GB
FLUX model between Replace jobs. For `.select` the held FLUX model and the upscaler are released only when the decision
doesn't fit as it stands, then the guard decides again. For every other kind the segmenter's kept models are released
in the same case the upscaler's are (decision doesn't fit).

### Masks: layers instead of strokes

- `MaskLayer` (`ImagenCore/Imaging/MaskLayer.swift`): `.stroke(BrushStroke)` or `.region(RegionMask, erases: Bool)`.
  `StudioState.maskLayers` and `JobRequest.maskLayers` replace `strokes` (a read-only `strokes` stays for the brush
  overlay and tests: the stroke layers in order). `Mask.render(_ layers:, size:)` applies them in order into one 8-bit
  buffer: paint sets 255, erase sets 0; a mask with nothing left is `MaskError.empty` as today.
- `RegionMask` (`ImagenCore/Segmenting/RegionMask.swift`): the click point, the source size, the three candidates
  (`[Float]` 256 × 256 logits each, cleaned) with their scores, and `chosen` (the best score first). Value type,
  `Sendable`, ~800 KB.
- **Mapping SAM's output to image pixels** (stretched frame, so x and y scale separately): image pixel centre (x + ½,
  y + ½) samples the 256² logits at u = (x + ½) · 256 / W − ½, v = (y + ½) · 256 / H − ½, bilinear, clamped at the
  edges. **Threshold: logit > 0** (SAM's own). Pixels are computed only inside the candidate's bounding box (logit
  cells > 0, mapped out by one cell) plus the dilation, so a small object in a 24 MP photo costs little.
- **Cleaning** (on the 256² grid, once per candidate when the result arrives): 4-connected components of cells > 0 under
  `RegionMask.minimumComponentCells` (12 cells ≈ 0.02 % of the image) are dropped unless they hold the click point's
  cell; holes (components of cells ≤ 0 not touching the border) under the same size are filled. Reason: the spike's
  one-pixel specks would otherwise each grow into a dilated square.
- **Dilation** (paint regions only): d = clamp(round(0.004 × max(W, H)), 3, 12) px — 4 px at 1024, 8 px at 2048,
  12 px at 3000+ — a square max filter (`vImageMax_Planar8`, separable, fast). Erasing regions are not dilated, so a
  kept object's margin survives where it touches a removed one. Reason: Replace/Remove already feather by
  max(4, 2 % of the crop); the dilation makes sure soft edges (hair, a halo, a shadow's rim) sit inside that feather
  instead of leaving a ghost outline.
- **Preview** for the canvas: the same raster at a long side ≤ 1024 (dilation scaled with it), as a white image with
  the mask as alpha, made once when the layer is created (`RegionMask.preview`), so drawing never upsamples per frame.

### Studio

- `StudioState.maskTool: MaskTool` (`.brush`, `.select`; raw values stored) beside `erasing`, saved in `AppSettings`
  (`maskTool`). **Ruling: default `.brush`, remembered.** Reason: today's behaviour for everyone first; someone who
  prefers clicking keeps it. `S` toggles the tool (like `E` toggles the eraser).
- Clicks (`select(at:mode:)`, `SelectMode` `.replace`, `.add`, `.subtract`):
  - plain click: the mask becomes this click's region alone (strokes and earlier regions go; ⌘Z brings them back);
  - Shift-click: the region is added on top (union);
  - Option-click: the region under the pointer is taken away (an erasing region); with nothing painted yet it does
    nothing and says "Nothing to take away yet."
  **Ruling: plain click replaces everything.** Reason: the Mac convention (Photoshop's selection tools: click = new,
  Shift = add, Option = subtract), and the most common intent is "this object"; Shift is the way to keep.
- One click at a time: a click while one is decoding is ignored (≤ 0.1 s; during a first load the canvas shows
  progress). No clicks while a job, check or Improve runs; `canEdit` is false while a click decodes.
- **Next outline** (toolbar button, shown when the last change is a click whose other candidates differ): replaces that
  layer's `chosen` with the next candidate by score (cycles). **Ruling:** SAM's three candidates are its answer to the
  part-or-whole ambiguity (rock 0.39); a button is discoverable and accessible, unlike a repeat-click gesture.
- **Undo (Ruling: one undo stack for the mask):** every mask change (stroke, click, Next outline, Clear) pushes the
  previous `maskLayers`; ⌘Z pops (100 levels kept). Titles: "Undo Brush Stroke", "Undo Selection", "Undo Clear".
  Clear becomes undoable (it wasn't). `EditKeyAction.undoStroke` becomes `undoMask`; `UndoState.hasStrokes` becomes
  `canUndoMask`.
- Warm-up: choosing Select with an image open (or opening an image while Select is chosen, the feature available)
  calls `prepareSelection` in the background; its failures are silent (the click reports). Opening another image,
  keeping a result, or starting a job cancels a warm-up and drops a late click result (checked by key).
- Messages (`selectMessage`, a chip under the toolbar, cleared by the next click; never `phase`):
  - low confidence (best score < 0.6): "Not sure about that one. Try Next outline, or Shift-click to add more."
  - nothing found (every candidate empty after cleaning): "Nothing found there. Try another spot, or use the brush."
  - engine failure: "Couldn't select there. Try another spot, or use the brush."
  - memory: the job's memory message; model missing: the availability refresh greys the tool out and the banner shows.
  - first load in progress (after 0.3 s): "Getting click-to-select ready…".
- Without the model: the Select segment stays selectable but looks greyed (help: "Needs a download: SAM 2.1 Tiny"); with
  Select chosen the canvas takes no clicks and the standard `FeatureBanner` for `.select` shows above it with Download
  / Open Settings. **Ruling:** a disabled segment can't be focused or explained to VoiceOver; a selectable one that
  leads to the banner can. When Replace/Remove themselves are unavailable their banner wins.

### UI (text sketch)

```
┌ canvas ─────────────────────────────────────────────┐
│   [photo]   lighthouse tinted accent, 45 %           │
│             ＋ crosshair pointer (Select tool)       │
└──────────────────────────────────────────────────────┘
 [Replace|Remove|Instruct|Extend|Upscale]                    Open…
 [Brush|Select]  Select subject  Next outline     ↶ Undo  ⓧ Clear     ← Select tool
 [Brush|Select]  Eraser  Size − ━━●━━ + 40 px     ↶ Undo  ⓧ Clear     ← Brush tool
 (chip) Not sure about that one. Try Next outline, or Shift-click to add more.
 [ Describe what goes there…              ] [Style ▾] [Replace]
```

The Select row drops the size controls, so both rows fit the 900-px minimum window. Pointer: crosshair in Select.

### Accessibility (Ruling: keyboard crosshair + Select subject)

- **Keyboard:** with the canvas focused and Select chosen, the arrow keys show and move a crosshair (2 % of the image
  per press, 10 % with Shift); Return selects there, Shift-Return adds, Option-Return takes away. The crosshair starts
  at the centre and is drawn with the brush outline's white/black ring. VoiceOver: the canvas value says the tool, the
  crosshair ("Crosshair at 40 % across, 60 % down") and the mask ("Selection covers about 12 % of the image").
- **Select subject** (button and VoiceOver action): a click at the centre of the most confident salient object Vision
  finds (`VNGenerateObjectnessBasedSaliencyImageRequest`, on-device, no download; the image centre when there is none).
  Reason: a blind or switch user can't aim, but "the subject" is the common case (remove a person, replace a product).
- After each click an announcement says the result: "Selected about 12 % of the image." / the messages above.
- The brush keeps working as before; `S`, `E`, `[`, `]` and ⌘Z are listed in the hints.

## Errors and edge cases

- **Tiny images** (< 64 px a side) can't be edited anyway (`imageTooSmall` at the job); clicks still work.
- **Huge images** (up to the 64 MP edit cap): the encoder sees 1024² either way; the full-size raster is computed per
  region inside its box, at the job (off the actor), not per click.
- **Very wide images** (8:1): the stretch distorts what SAM sees; quality drops but nothing fails. Not in scope.
- **Alpha:** transparent pixels are mid-grey to the encoder; the mask is as for any image.
- **Click off the image:** ignored (the canvas maps it to nil).
- **Model changed on disk:** its stamp fails, `choosePlan` hashes it (the click waits, no progress UI: ~80 MB hashes in
  well under a second); a failed hash → model missing → greyed out with Download.
- **GPU decoder failure:** never reached (no GPU units); an ANE failure falls back to the CPU per model.
- **A job while models are loaded:** FLUX's guard frees the segmenter (~255 MB) only if the FLUX plan wouldn't fit.

## Memory

The catalog peak is the process footprint of: loading the three models, encoding one image, decoding one click.
**Provisional 536,870,912 (512 MiB)**, twice the spike's 255 MB, until the plan's GPU test measures the app's path
(three runs, each alone): if the highest exceeds 429,496,730 (0.4 GiB) the catalog takes highest × 1.25, rounded up to
a MiB. The guard's 3 GiB headroom applies as for every kind. The full-size raster at the job is the Replace job's
memory, already inside FLUX's measured peaks (one 8-bit plane, ≤ 64 MB at 64 MP, plus one region box at a time).

**Measured 2026-12-22** (`SelectGPUTests/testPeak`, M-series Mac with 64 GB, each run alone: a 4000 × 3000 image,
warm-up + 10 clicks; process footprint peak, including the test process and the 48 MB image): 325,846,048 /
325,846,024 / 325,977,120 bytes (≈ 0.30 GiB). Under the 0.4 GiB threshold, so the catalog keeps 536,870,912 and the
peak is no longer marked provisional. Timings: first click 5.2 s (three compiles, load, encode), a new engine's first
click from the compiled cache 1.8 s, a click on an encoded image 0.18 s. CPU-only matches the Neural Engine (scores
equal, IoU 0.9998). The synthetic disc and rectangle: IoU 0.995 / 0.998, scores 0.99.

`Mask.render` at 64 MP (8000², five regions, `testMaskRenderPeakAt64MP`): +207 MB over the start (the shared plane
plus a full-size region buffer at a time), 0.20 s in a release build (33–35 s in a debug build). Inside FLUX's peaks
at that size, but a later change could rasterize each region into its box only.

## Security

- Network unchanged: the nine files come from `huggingface.co/apple/coreml-sam2.1-tiny/resolve/<pinned>/…`, hashed
  against the catalog before they count; no token (not gated); SEC-3P-1 waiver unchanged.
- Core ML gets only local, verified packages and their stamped compiled copies (the upscaler's trust rule, per package).
- The opened image never leaves the Mac; embeddings live in memory only; nothing about a selection is written to disk.
- No new parsing of untrusted files (the image is loaded by `ImageLoader` as today).

## Tests

- Catalog: the bundled entry exact (files, sizes, hashes, licence, peak, tasks); refusals: a segmenter listing
  `replace`, a FLUX variant listing `select`, a segmenter with q8, steps 4, two components, or a `select` peak at side
  512; existing catalog tests unchanged.
- Selection/availability/table: `.select` picks SAM on every supported tier, `notInstalled` without it, unsupported Mac;
  the Settings row; banner copy; disk need counts `.mlpackage` files twice.
- Compiled cache: per-package sidecars side by side; a legacy `.imagen-compiled` removed; the upscaler's cache tests
  pass with the new name.
- RegionMask: mapping on square and 3:1 images (a logit step lands on the right pixel column), threshold at 0, bilinear
  between cells, speck removal and hole filling (the click's component kept), dilation exact (a 1-px dot → (2d+1)² square),
  box-limited raster equals a full raster, preview equals a downscaled full raster within one pixel of edge.
- Mask layers: render order (paint region → erase stroke → erase region), `MaskError.empty`, strokes-only requests
  render exactly as before (every existing Compositor/JobRunner mask test unchanged).
- Engine (fake `SAMModels`): one encode per key, re-encode on a new key, per-model CPU fallback, serial calls,
  cancellation keeps models, `releaseMemory`, wrong model description refused, point mapping into the 1024 frame, the
  BGRA input drawing (stretch, grey under alpha).
- Runner: `select` plans, guards and calls the segmenter; FLUX's held model kept when the plan fits and freed when it
  doesn't; `.select` JobRequest refused; model missing; no content check.
- Studio: replace/add/subtract, subtract with nothing ignored, Next outline cycles and undoes, undo stack titles and
  limit, Clear undoable, stale results dropped after a new open, clicks ignored while running or decoding, tool saved,
  greyed tool → banner state, keyboard crosshair moves/clamps/selects, Select subject point (fake saliency), messages.
- Opt-in GPU (`IMAGEN_MLX_TESTS=1`, scratch models root by hard links, never downloads): synthetic shapes (IoU ≥ 0.9),
  the README lighthouse when given, embedding reused per key, compiled cache reused by a new instance, CPU-only equals
  ANE scores within 0.02, measured peak; end to end with FLUX: click + Remove through `StudioState`.

## Docs and screenshots

- Screenshot state `select` (`IMAGEN_SCREENSHOT_STATE=select`, `IMAGEN_SCREENSHOT_IMAGE`, `IMAGEN_SCREENSHOT_POINTS` =
  `x,y` fractions separated by `;`, each optionally prefixed `+` add or `-` take away; default `0.5,0.5`): Edit,
  Replace, Select tool, the clicks run through the real segmenter (not a job; nothing saved). README image
  `docs/screenshots/select.png`, caption "Click to select: click an object and its outline becomes the mask."
- README: Features; How to → "Select an object with a click" (tools, Shift/Option, Next outline, keyboard, Select
  subject, first use takes a few seconds); Settings → Models; Acknowledgements (SAM 2, Apache-2.0); Roadmap; GPU test
  commands. CHANGELOG Unreleased. CLAUDE.md (Layout, Architecture rules: the segmenter engine, mask layers, the guard
  rule for `.select`, screenshot state, GPU commands, milestone). SECURITY.md (Core ML packages as plain pinned files;
  nothing new from the network). This design's M2 line in `2026-12-21-imagen-design.md`.

## Rulings (summary)

1. Approach A: one-point prompts composed as mask layers (not a growing multi-point prompt; no Vision fallback).
2. Plain pinned files (nine), no zip; disk check counts `.mlpackage` files twice.
3. `select` is an `ImageTask` and `WorkKind` (sizeless) but never a job (`JobError.unsupportedTask`).
4. `CompiledModelCache` sidecar per package (`.imagen-compiled-<name>`); the legacy sidecar is removed.
5. The app draws the encoder input itself: stretched 1024², sRGB, transparent → mid-grey.
6. Per-model CPU fallback; never GPU units.
7. A click never evicts FLUX's kept model unless the plan doesn't fit.
8. No content limits for selection (no text, nothing saved); the edit job keeps its checks.
9. Threshold logit > 0; speck/hole cleaning at 12 cells; dilation clamp(round(0.004 × long side), 3, 12) px for paint
   regions only, square max filter.
10. Explicit Brush | Select tool, default Brush, remembered; `S` toggles.
11. Plain click replaces the whole mask; Shift adds; Option takes the clicked object away (ignored on an empty mask).
12. Next outline cycles SAM's three candidates; best score first.
13. One mask undo stack (strokes, clicks, Next outline, Clear), 100 levels.
14. Greyed Select stays selectable and shows the standard banner.
15. Accessibility: keyboard crosshair + Return, and Select subject via Vision objectness saliency.
16. Provisional peak 512 MiB until measured (raise to measured × 1.25 if over 0.4 GiB).
17. Screenshot state runs the real segmenter (not a job) so the README shows a real outline.
