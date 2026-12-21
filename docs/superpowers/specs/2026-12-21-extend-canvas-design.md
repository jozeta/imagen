# Extend canvas (M2): design and spike

Date: 2026-12-21 · Status: product rulings given by the owner; the "my call" items below are open for review.
Machine: Apple M5 Pro, 64 GiB, macOS 27.2 · Package: flux-2-swift-mlx 3.2.0 (unchanged).

## Intent

The opened image gets more picture around it: wider for a banner or desktop, taller for a phone, square for a
profile picture, or zoomed out. The user picks a layout, optionally describes the whole scene, and presses
**Extend**. The original pixels stay exactly as they were; only the new area is made up. Like every other feature,
the app picks the model and the size.

## Rulings (owner, not reopened)

- A 4th edit action, **Extend**, beside Replace, Remove and Edit by instruction, for the opened image.
  `AppFeature.extend` with its own catalog task `extend`, greyed out like the others when no installed model lists it.
- **Layout presets, not per-side pixels:** Wider (16:9), Taller (9:16), Square (1:1), Zoom out (every side +25 %,
  so the canvas is 1.5 × the image). Presets only grow the canvas; a preset that wouldn't grow it is disabled.
- **Optional prompt** describing the whole scene; empty → a fixed neutral continuation prompt. No VLM, no
  `upsamplePrompt`.
- **Work size:** the canvas's long side ≤ the tier's edit work size (the source is fitted down if needed); padding in
  multiples of 32; sources that aren't multiples of 32 work. The result is scaled to the original's scale and the
  original is pasted back at full resolution (sharp keep region), like Replace/Remove's composite rule. History
  stores it like other edits.
- **Memory guard:** a new work kind `.extend` with measured peaks. **Content limits:** the same checks as other
  edits (prompt words; a face in the opened image + sexual/nude words is refused), before anything loads.

## Spike

Method as in `2026-12-21-post-m1-spike.md`: a throwaway release-build driver (deleted, not committed), one process per
run, peak = `/usr/bin/time -l` "peak memory footprint", wall time = the whole process with a warm file cache,
4 steps, guidance 1.0, the package's default memory settings, the pipeline built exactly as `PackagePipeline.make`
does (q4 = the bf16 checkpoint quantized to int4 at load + the 4-bit Qwen3; q8 = the int8 checkpoint + 8-bit Qwen3;
bf16 + 8-bit Qwen3). All three variants are installed on this Mac, so every cell below is measured. A watchdog
(52 GiB / 300 s) never fired. The owner's idle debug app shared the GPU. Images (outside the repo):
`~/Pictures/imagen-m1-check/extend/` (`*-raw.png` = the model's canvas, `*-final-soft.png` / `*-final-hard.png` =
scaled to the original's scale with the original pasted back with the ramp / without it).

Sources: `source-bench.png` (photo, a bench whose ends come near the image edges), `style-cinematic.png` (dog on a
night street), `style-watercolour.png` (watercolour vignette on white paper), all 1024².

### What the package offers

- `Flux2OutpaintingChain` builds a canvas (mid-grey Gaussian noise strips, the source pasted at `(left, top)`), a
  "smart" mask (white strips, a 32-px ramp *inside* the keep region on each side that grows, black keep) and runs
  `Flux2MaskedInpaintingChain` with the **source as the I2I reference** (`referenceImages: [image]`), strength 1,
  `maxPixels` = the canvas. RePaint puts the re-noised source latent back outside the mask at every step.
- It rounds each padding **up** to 32 and throws `invalidInput` when the canvas isn't a multiple of 32, so a source
  whose sides aren't multiples of 32 can't be placed by it. It does not expose `compositeOnOriginal` (the kept area
  comes back VAE-roundtripped).
- The reference goes through the package's default `maxReferencePixels` (1 MP); it never sees more than that.
- **Decision (my call): build the canvas and mask in `ImagenCore` and call `Flux2MaskedInpaintingChain` directly**
  with `referenceImages: [workSource]`, `useImageAsReference: false`, strength 1, `compositeOnOriginal: true`,
  `maxPixels` = canvas area. That is the outpainting chain's recipe minus its placement limits, the geometry becomes
  unit-testable without a GPU, and the memory is the same (the outpainting chain only wraps this call). Checked in the
  spike: a 559 × 566 source at offset (235, 5) on a 1024 × 576 canvas (`source-bench-q8-1024-odd-n2-s1-*`) ran
  cleanly, seam ratio 1.16, peak 13.25 GB, same as the chain's 16:9 runs.

### Peaks (worst layout: canvas L × L, source (L − 64)², so the reference is nearly the whole canvas)

| variant | side | seconds (wall) | peak bytes (run 1) | peak bytes (repeat) |
|---|---|---|---|---|
| q4 | 512 | 7.3 | 8,871,248,784 | |
| q4 | 768 | 14.1 | 12,207,981,504 | 12,204,934,080 (zoom out) |
| q4 | 1024 | 29.5 | 17,113,760,704 | 17,113,727,936 |
| q4 | 1536 | 55.1 | 33,689,584,600 | 33,689,846,792 |
| q8 | 512 | 7.5 | 10,351,740,512 | |
| q8 | 768 | 14.8 | 13,180,257,840 | |
| q8 | 1024 | 29.8 | 17,113,596,840 | 17,113,662,400; **17,849,796,456** (zoom out, highest of 22 runs at 1024²) |
| q8 | 1536 | 56.0 | 33,689,682,904 | 33,689,682,880 |
| bf16 | 512 | 8.1 | 14,248,221,152 | |
| bf16 | 768 | 15.4 | 16,627,800,592 | |
| bf16 | 1024 | 29.8 | 20,525,882,064 | 20,525,062,816 |
| bf16 | 1536 | 56.8 | 33,689,863,152 | 33,689,568,216; 33,673,724,888 (zoom out) |

- Extend costs what Replace costs at the same side (catalog Replace: q4 1024 17.10 GB, any variant 1536 33.65 GB):
  at 1024 and 1536 the VAE/activations, not the weights, set the peak, so q4 and q8 are identical there.
- Run-to-run spread: the 22 q8 runs on a 1024² canvas (all layouts, prompts and seeds) peaked between 17.11 and
  17.85 GB (MLX cache), as the earlier
  spike saw. The peak follows the canvas's pixels, not the reference's size (16:9 at 1024 × 576: 13.0–13.5 GB;
  zoom out at 1024² with a 672² reference: 17.1–17.85, the same as the worst layout).
- Time ≈ Replace at the same side: 16:9 / 9:16 at 1024 × 576 ≈ 12–13 s, zoom out at 1024² ≈ 21 s (q8).

**Catalog peaks (kind `extend`):** the highest measured per cell; where a cell was only run twice (q4 and bf16 at 1024)
add the 0.74 GB spread seen across those 22 q8 runs; the guard adds its 3 GiB headroom on top.

| variant | 512 | 768 | 1024 | 1536 |
|---|---|---|---|---|
| q4 | 8,871,248,784 | 12,207,981,504 | 17,849,796,456 ¹ | 33,689,846,792 |
| q8 | 10,351,740,512 | 13,180,257,840 | 17,849,796,456 | 33,689,682,904 |
| bf16 | 14,248,221,152 | 16,627,800,592 | 21,261,917,816 ² | 33,689,863,152 |

¹ q4 = q8 at 1024 and 1536 in every paired run, so q8's highest is used. ² 20,525,882,064 + 735,999,616 (the q8
spread), conservative, not a single measured value. Sides 2048 are not reachable (edits stop at 1536). All numbers
are from this 64 GB Mac; on 16 GB the package's own settings may peak lower, so they are on the safe side.

### Quality (4 steps)

Seam ratio = mean |Δ| across the original's edge ÷ mean |Δ| of neighbouring pixel pairs 8–40 px away, on the final
image (1.0 = no visible edge). keepMAD = mean absolute difference of the raw canvas's keep interior vs the work
source (0–255).

- **Keep region (RePaint):** preserved in layout and content, but VAE-roundtripped: keepMAD 7–19 on these
  high-detail images (foliage highest). So the raw canvas must not be the result: paste the original back.
- **Paste-back with or without the ramp:** a hard paste gives a visible edge (seam ratio 2.3–6.4; 11.7 and 18.8 on the
  cinematic and watercolour images); pasting with the same 32-work-px ramp scaled to the original's scale gives
  0.76–1.6 (watercolour 2.07), invisible on every photo viewed. **Decision: blend the original over the ramp, keep
  everything inside the ramp byte-identical.**
- **Wider / Taller / Square (two sides): clean.** Every two-sided run looked at (bench and cinematic, 16:9 and
  9:16, two seeds each; odd placement) continued the street, lawn and trees without a visible edge.
- **Zoom out in one pass: echoes.** Extending all four sides at once duplicated a fragment of an object that touches
  the edge (a second bench end, a second dog's body under the dog) in **11 of 13** runs (bench seeds 1, 2, 3, 11, 12 with three
  prompts, the cinematic dog; q4 768, q8 1024, bf16 1536), and twice left a visible rectangle around the original. Neither 8
  steps (1 of 2 clean, 37 s) nor a 96-px ramp (worse: ghosted copies) fixed it; without the reference image it was
  worse still (tone edge, odd objects).
- **Zoom out in two passes: clean.** Left/right first (canvas 1.5W × H), then top/bottom on that result
  (1.5W × 1.5H), each pass a two-sided extension: both seeds that echoed in one pass came out clean
  (`pass1-s2-*`, `pass1-s3-*`). Cost: 15 + 22 s at q8 1024 instead of 21 s; each pass peaks no higher than one pass at
  the final canvas (17.84 GB). **Decision (my call): Zoom out runs as two passes.**
- **Prompt:** at the same seed the neutral and a hand-written scene description gave nearly the same result; the
  echoes came with either. A one-word style look is not appended (the reference image carries the look).
- **Images with a border or vignette** (the watercolour on white paper) get more vignettes side by side, not a
  wider painting. Expected; documented in the README how-to.

### Neutral prompt (empty text)

`One continuous, seamless image of the same scene, with consistent lighting, perspective, colours and style
throughout` (used for most runs above). With the user's text: `<text>, one continuous seamless image, consistent
lighting, perspective and colours`.

## Design

### Layouts and geometry (`ImagenCore`, no GPU)

- `ExtendLayout`: `wider` (16:9), `taller` (9:16), `square` (1:1), `zoomOut` (1.5 ×). Raw values are stored in the
  history's PNG metadata; never rename one.
- Target canvas at the original's scale: the original centred; Wider/Taller/Square grow only the axis that is short
  of the target aspect. A preset is **enabled** when it grows the canvas by at least 2 % on that axis (my call; below
  that the strips are a few pixels and not worth a run) and the work source stays at least 64 px on its short side;
  otherwise disabled with its reason ("Your image is already 16:9 or wider.", "… too narrow for this layout").
  Zoom out is enabled unless the image is too small.
- Work size: `k = min(1, side / long side of the target)`; a work canvas whose short side would be under 256 is scaled
  up to 256 (as `Compositor.upscaledForModel` does) as long as the long side stays ≤ `side`, else the layout is
  disabled. Each work-canvas side is rounded to the nearest multiple of 32 (never below the work source's side,
  never above `side`); the final canvas is the work canvas divided by `k`, so the output's aspect may differ from the
  exact ratio by under 32 work px (< 1 % at 1024 × 576, about 3 % at 512 × 288).
- The work source is placed at whole-pixel offsets; it need not be a multiple of 32.
- **Output cap:** a final canvas over 64 MP (`ExtendGeometry.maxOutputPixels`: at 4 bytes a pixel its PNG stays under
  `ImageLoader.defaultMaxBytes`, so the result can be opened again; reduced from 100 MP in review) is
  scaled down as a whole; then the original is scaled too, and the note says so.
- **Zoom out = two passes:** pass 1 grows left and right to 1.5W, pass 2 grows top and bottom of pass 1's
  work-scale output. Both passes share the work scale `k`; the original is pasted back once, at the end.

### Canvas, mask and finish (`ImagenCore`)

- Canvas: the work canvas filled with mid-grey Gaussian noise (mean 128, σ 32, seeded from the job's seed) with the
  work source drawn at its offset. Mask: 255 in the new strips, 0 in the keep, a linear ramp over 32 work px
  (at most half the keep's side) inside the keep on each side that grows, no ramp on sides that don't.
- Finish: scale the model's canvas to the final size, then blend the original at its offset with the ramp scaled by
  `1/k`. Every pixel of the original inside the ramp is byte-identical to the original (as `Compositor.blend` does for
  Replace).

### Engine

- `EngineInput.extend(canvas: CGImage, mask: CGImage, reference: CGImage)`; `PipelineDriving.extend(_:canvas:mask:
  reference:progress:)`; `PackagePipeline` calls `Flux2MaskedInpaintingChain` as above. `PackagePipeline` stays the
  only file that calls the package; the package never downloads.
- `JobRunner` runs one or two `EngineRequest`s for one job (progress 0–0.5–1 for two), all under the one plan the
  memory guard chose; Cancel between or during passes stops the job and saves nothing.

### Selection and the memory guard

- `ImageTask.extend` (raw value `extend`, stored in the history), `WorkKind.extend`, `AppFeature.extend`
  ("Extend"; `editsImages`). Catalog: every Klein variant lists `extend` in `tasks` and the peaks above.
- `WorkSizes.maxSide(.extend)`: small 768, medium 1024, large 1024, xlarge 1536 (the edit sizes), for every style.
  The guard steps down (… → 1024 → 768 → 512, then smaller variants) as for other kinds; Zoom out is judged once,
  at the final canvas's side, which bounds both passes.

### Studio

- Edit picker: **Replace · Remove · Instruct · Extend**. With Extend chosen: no brush; four layout buttons (Wider 16:9,
  Taller 9:16, Square, Zoom out), the first enabled one chosen when an image opens, each disabled one with its reason
  as help and accessibility hint; the text field's placeholder "Describe the whole scene (optional)"; the Style menu
  hidden (the opened image sets the look); the button **Extend** (⌘↩), enabled with an image, an enabled layout and
  the feature available, text or not.
- The canvas previews the new size: the image inside a dashed outline of the new canvas, the new area hatched;
  accessibility label "The image will grow to W × H." A size chip: "Will be made at W × H, then scaled to your image."
- The result is shown like other edit results (keep it as the new image, or go back). Progress and Cancel as today.
- **History:** task `extend`, prompt = the user's text (may be empty; the thumbnail then reads "Extended to 16:9"),
  PNG metadata `layout`. **Edit this** opens it (extend again, or Replace on the new area). **Use again** stays a
  Create-only action, as for every edit (an edit's settings need its source image, which the history doesn't keep).
- FeatureBanner: the same greyed-out message and Download as other edits.

## Edge cases

- **Tiny images:** under 64 px on a side the edit is refused as today (`imageTooSmall`); small images are scaled up
  only so the work canvas's short side reaches 256.
- **Very wide or tall images:** a 10:1 panorama can't go Taller (the work source would be under 64 px tall) and is
  already wider than 16:9 → those presets are disabled; Square stays. Zoom out is disabled too (`canvasTooThin`):
  its first pass is as tall as the image, and every canvas the model gets must be at least 256 px on its short side
  at the work side (about 2.5:1 at 1024, 4:1 at 1536). A 1 × 1 image is disabled for Square.
- **Already at the size:** a 1920 × 1080 image has Wider disabled ("already 16:9 or wider"); a square one has Square
  disabled.
- **Large photos:** a 24 MP photo made wider is 42.7 MP: allowed (≤ 64 MP); zoomed out it is 54 MP, also allowed; over
  64 MP the output is scaled down and
  the note says so.
- **Cancel:** during the model load, a pass, or between the two passes: back to idle, nothing saved, models unloaded
  as for any job.
- **Memory guard:** stepping down shows the usual "made smaller to fit free memory" note; `.largestMeasured` for a
  variant without a peak at the tier's side shows "the largest size for this model". No fit → the usual message.
- **Content limits:** prompt words checked first; with refused words the opened image is checked for a face
  (`FaceDetector`); refusal before anything loads. An empty prompt is never refused.
- **Borders and frames** repeat (see the watercolour); the README says to crop them first.
- **Echoes** are rarer with two passes but not impossible; the README says to press Extend again for another try.

## Accessibility

Layout buttons are a labelled group, keyboard reachable (Tab, Space), with visible focus and the disabled reason as
the hint; ⌘↩ runs Extend; the preview's label states the new size; the result is announced like other edits. The
toolbar fits the 900 × 600 minimum window without clipping.

## Screenshots

A debug screenshot state `extend` (`IMAGEN_SCREENSHOT_STATE=extend`, with `IMAGEN_SCREENSHOT_IMAGE`,
`IMAGEN_SCREENSHOT_PROMPT` and `IMAGEN_SCREENSHOT_LAYOUT`, a layout raw value, default `wider`): the Edit screen with
Extend chosen and the preview outline. README image `docs/screenshots/extend.png`, captioned "Extend: choose a
layout; the new area is drawn around your image."

## Not in scope

Per-side pixel controls, anchoring the image off-centre, more than one result per run, upscaling the output.
