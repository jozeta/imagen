# Upscale (M2): design

Date: 2026-12-21 · Status: product rulings given by the owner; the "my call" items below are open for review.
Spike: `.superpowers/sdd/m2-upscale/spike-upscale-select.md` part A (Apple M5 Pro, 64 GiB, macOS 27.2.1).

## Intent

The opened image gets two or four times larger with real detail, not blur: a phone photo for a print, a 1024² result
for a wallpaper. The user picks ×2 or ×4 and presses **Upscale**. No description, no style. Like every other
feature, the app picks the model; the model runs on the Neural Engine, so it doesn't compete with FLUX for the GPU.

## Rulings (owner, not reopened)

- A 5th edit action, **Upscale**, beside Replace, Remove, Instruct and Extend, for the opened image: ×2 and ×4 as
  buttons like Extend's layouts, each disabled with its reason when the result would pass the 64 MP output cap shared
  with Extend. No prompt, no Style menu. The result is the whole image (nothing composited back). History label
  "Upscaled ×2" / "Upscaled ×4".
- Its own catalog model, **Real-ESRGAN x4plus** (Core ML): `VincentGOURBIN/RealESRGAN-CoreML` @
  `da0d01ce79946e6a62563eaf900ff9844af1f67f`, `RealESRGAN-x4plus.mlpackage.zip` (30,996,079 bytes, SHA-256
  `61d44a58…e64599`), ungated, BSD-3-Clause (card + upstream `xinntao/Real-ESRGAN`, © 2021 Xintao Wang). Listed in
  Settings → Models (feature "Upscale", recommended memory: any supported Mac); Upscale is greyed out with the
  usual banner until it is installed. Never the `UltraSharp` file in that repo (CC BY-NC-SA upstream).
- The zip is verified, every entry validated, then unpacked by the app's own extractor (no `ditto`, see "Unpack")
  into a temp folder inside the models folder, the inner files' SHA-256s checked, then moved into place atomically; the compiled `.mlmodelc` is cached
  in the models folder. Tiles of 256 with a 16-px feathered overlap; ×2 is ×4 then a downscale;
  `.cpuAndNeuralEngine` with a `.cpuOnly` fallback.

## Spike facts this design relies on

- Input `input` Float16 1 × 3 × 256 × 256, RGB in [0, 1]; output `output` Float16 1 × 3 × 1024 × 1024 (clamp to
  [0, 1]; honour the output's strides). Fixed shape: images are tiled.
- ANE: 0.12–0.15 s a tile; 512² → 2048² in 1.3 s, 1024² → 4096² in 3.8 s. First load of a compiled model at a new
  path ~2.6–3.2 s (the system builds the ANE plan); at the same path again 0.07 s (checked 2026-12-21: compile 0.15 s,
  move the `.mlmodelc` to a stable folder, load twice).
- Seams: with no overlap a faint seam shows in flat areas (neighbour jump 5.07 vs 1.7–1.9 beside it); with 16 px
  dropped from each neighbour it is gone (2.00 / 2.47).
- **Worst case measured for this design** (2026-12-21, same scratch tool, `/usr/bin/time -l`): 2000² → 8000²
  (64 MP, 81 tiles) on the ANE: 9.5 s of tiles, process **peak footprint 1,337,116,280 bytes** (output buffer, its
  `CGImage` and the PNG write dominate; the model is ~150 MB).
- **Measured through the app's path** (2026-12-22, `UpscaleGPUTests`, M5 Pro 64 GB, each peak test run alone; the
  process's `ledger_phys_footprint_peak` from `TASK_VM_INFO`, test process included):

  | Case | Build | Runs | Peak footprint | Time |
  |---|---|---|---|---|
  | 2000² ×4 (64 MP, 81 tiles) | debug | 3 | 406,717,520 – 407,848,016 | 53.5 – 58.7 s |
  | 4000² ×2 (64 MP, 324 tiles) | debug | 3 | 492,324,016 – 496,207,048 | 159.6 – 265.9 s |
  | 2000² ×4 | release | 1 | 407,176,320 | 36.7 s |
  | 4000² ×2 | release | 1 | 492,291,248 | 103.0 s |
  | 1000² ×4 (first job, compiles) / ×2 | release | 1 | – | 29.2 s / 9.8 s |

  The highest, 496,207,048 bytes, is far under 1.6 GiB, so the catalog keeps 2,147,483,648 (no change). The app's
  path stays well under the scratch tool's 1.34 GB because the output buffer is handed to its `CGImage` without a
  copy. Core ML's and the Neural Engine's own buffers outside this process aren't in the figure. The compiled cache:
  a second engine instance loads from it and finishes its first tile 0.54 s after the job starts (no compile).
  ×2 equals a Lanczos half of ×4 (mean |Δ| 0.02–0.03 of 255), and no seam shows across the bands (neighbour jump at
  each band centre 1.13–1.50 against 1.05–1.67 beside it).
- `/usr/bin/ditto -x -k` (checked 2026-12-21 with crafted zips) creates symbolic links stored in a zip, applies modes
  from any host, ignores CRCs and overruns, and unpacks a stored record hidden after a deflate stream that ends before
  its entry's bytes do (2026-12-22 review). So it isn't used: the app extracts the listed entries itself.

## Design

### The first non-FLUX model in the catalog (my call)

- `ModelVariant.engine: ModelEngine` — `flux2` (the default when absent, so today's entries are unchanged) or
  `coreml-upscaler`. `ImageTask.upscale` (raw `upscale`) has `engine == .coreMLUpscaler`; every other task `.flux2`.
  The catalog refuses a variant listing a task of another engine, so FLUX variants can never list `upscale` and the
  upscaler can only list `upscale`.
- `ModelSelector` keeps its FLUX rules untouched for FLUX tasks (the tier ladder of known variant IDs). For a task of
  another engine there is no ladder: the candidates are the catalog's variants of that engine doing the task, in
  catalog order (installed ones only when `installed` is given), on any supported tier; a Mac under 16 GB stays
  unsupported. `FeatureAvailability`, the banner's `noModel(recommended:)` and `JobRunner.choosePlan` (with its
  model check) all go through it unchanged.
- `Quantization.fp16` (the weights are Float16), `ComponentRole.upscaler`, `defaultSteps: 1` (one pass; validation
  for that engine requires exactly 1). Optional `copyright` for About's credit line.
- `WorkKind.upscale` is sizeless like `improve`: one peak at side 0, `WorkSizes.maxSide(_, .upscale) == 0`, so
  `MemoryGuard.decide` judges it as it judges Improve (load or refuse; nothing to step down to). Its peak is the
  whole job at the largest output allowed (64 MP), so it bounds every smaller job. Catalog value: **2,147,483,648**
  (the 1.34 GB scratch measurement plus margin for the app's own copies) until the plan's GPU test measures the app's
  path; if that exceeds 1.6 GiB, the catalog takes measured × 1.25. The guard's 3 GiB headroom applies as for every
  kind. When it doesn't fit, `JobRunner` frees both engines' kept models and decides again.
- Settings → Models: the row's recommended tier is `.small` (shown "16 GB": every supported Mac) and it carries
  **Recommended** on every supported tier (it is the model every tier uses for Upscale); "Needs more memory" never
  applies. Size = the download (31 MB); on disk it is ~100 MB (zip kept + unpacked + compiled).

### Archives: download, unpack, check (my call: keep the zip)

- `ModelFile.unpack: [ModelFile]?` lists a `.zip` file's inner files (paths relative to the component's folder, all
  under one top folder, e.g. `RealESRGAN-x4plus.mlpackage/Manifest.json`, with size and SHA-256). The catalog
  validates them like other paths (relative, no `..`, no collisions with any other file of the component) and allows
  `unpack` only on `.zip` files, one level deep.
- `ModelComponent.installedFiles` = the downloaded files plus every unpacked file. The `.imagen-complete` marker
  stamps them all; `ModelStore.state`, `ModelCheck` and the first-use check use `installedFiles`, so the stamp rule
  ("a file whose stamp no longer matches is hashed again before it counts") covers the inner files. Downloads and
  "bytes to download" still count only the downloaded files.
- The zip stays in the component folder after unpacking: a changed inner file is reinstalled from it without the
  network (the download step finds the zip in place, hashes it, and unpacks again), and `ModelCheck` keeps one rule.
- Unpack (`Unpacker`, in `ImagenCore/Download`), after the zip's SHA-256 matched:
  1. Read the zip's central directory and local records (`ZipDirectory`, a small reader: end record, central entries;
     no zip64, no encryption, no data descriptors, no comment, ≤ 64 entries; the directory ends at the end record; the
     local records tile the archive up to the directory and agree with it on name, flags, method, CRC and sizes; extra
     fields only 0x5455 and 0x7875, the two the pinned zip carries): every name relative, UTF-8, no `..`, no `\`, no
     empty or `.` component, under the expected top folder (split and compared as bytes); no entry with a symbolic-link or other non-regular mode, or unsafe permission bits, from any host; the
     regular entries are exactly the catalog's inner files at their sizes; the uncompressed total equals theirs.
  2. `ZipExtractor` writes exactly those entries into `<temp>`, a new `.imagen-unpack-<UUID>` folder inside the
     component folder (same volume, so the final move is a rename): each entry's compressed bytes read at its data
     offset, stored ones copied, deflated ones inflated with zlib (raw deflate) in chunks, the stream ending exactly at
     the last compressed byte; exactly the entry's size and CRC-32; files `O_CREAT | O_EXCL | O_NOFOLLOW` at 0644,
     folders 0755, every parent opened `O_NOFOLLOW`; the zip's modes and extra fields never applied. A write error
     (a full disk) is reported as not enough disk.
  3. Walk `<temp>` without following links (`lstat`): only regular files and folders, nothing but the expected paths
     and their parent folders.
  4. Hash every inner file; size and SHA-256 must match the catalog.
  5. Move the top folder into place: `rename(2)` when the destination is absent, else `renamex_np(RENAME_SWAP)` and
     remove the swapped-out old tree; without the swap (exFAT, SMB) the old tree is parked as `.imagen-old-<UUID>`,
     the new one renamed in, then the old one removed (put back if the new one can't follow). Trees are removed after
     giving their real folders owner rwx (`fchmodat` without following links). Remove `<temp>` on every path (success, failure, cancel). Leftover
     `.imagen-unpack-*` folders and parked `.imagen-old-*` trees from a crash are removed at the next unpack of that
     component.
  Any failure is `DownloadError.badArchive(file:)` ("The downloaded model was damaged…") and the marker isn't
  written.
- A component's marker is written only after its files are downloaded **and** unpacked and checked.

### Compiled model cache

- `CompiledModelCache` (`ImagenCore/Upscaling`, compile step injected): the `.mlmodelc` lives at
  `<component folder>/RealESRGAN-x4plus.mlmodelc` with a sidecar `.imagen-compiled` (JSON: the source revision and
  the inner files' verified stamps, the OS build `kern.osversion`, and each compiled file's stamp and SHA-256).
- It is used only when: the component is `.installed` (its inner files' hashes were verified under the current
  stamps), the sidecar's source stamps equal the marker's, the OS build matches, and every compiled file is a regular
  file with its recorded stamp (no extras, no links). Otherwise it is deleted and compiled again from the verified
  `.mlpackage` (`MLModel.compileModel(at:)`, which writes to a system temp folder), copied into a temp folder inside
  the component folder, stamped, and renamed into place. A models folder that can't be written compiles to the
  system temp folder for this launch only.
- Core ML is only ever given these local URLs: no `MLModelCollection`, no model deployment; nothing fetches a model
  but `ModelDownloader`.

### Engine and tiling

- `ImagenCore`: `UpscaleFactor` (`x2 = 2`, `x4 = 4`, raw values stored), `UpscaleRequest`, the `UpscaleEngine`
  protocol (`upscale(_:progress:)`, `releaseMemory()`), `UpscaleTiling` (tile origins and feather weights, pure
  geometry) and `TileUpscaler` (runs an image through a `TileModel`, a protocol a fake can implement).
- Tiles: 256 input px, neighbours share 32 px (step 224); the last tile in a row/column is aligned to the edge; an
  image under 256 on a side is padded by repeating its edge pixels and the padding is cropped from the output. Each
  tile's output (×4) is, for ×2, first scaled by ½ with vImage's high-quality (Lanczos) scaler, so the full ×4 image
  never exists and memory follows the output size. Blending: in each shared band the later tile's weight rises
  linearly from 0 at its edge to 1 across the band (product of its left and top ramps), composited over the earlier
  output in raster order; image edges get no ramp. Equal tiles give exactly the same pixels; per-tile edge
  artefacts of the downscale sit where the weight is 0.
- Pixels: the image is drawn into 8-bit sRGB RGBA (premultiplied, as `Compositor` does), unpremultiplied when it has
  alpha; RGB goes through the model; alpha (if any isn't 255) is scaled separately with the high-quality scaler; the
  output is premultiplied again. Colour is converted to sRGB (as every edit does).
- New target `ImagenEngineCoreML` (the only code that imports Core ML): `CoreMLUpscaleEngine` keeps one loaded model
  between jobs (`.cpuAndNeuralEngine`; if the first prediction throws, it reloads once with `.cpuOnly` and carries
  on), runs one upscale at a time, checks cancellation between tiles (≤ 0.15 s), and unloads on `releaseMemory()`.
  `CoreMLTileModel` converts planar Float ↔ Float16 `MLMultiArray`, honouring strides. A component that isn't
  installed is an `EngineFailure` with `isModelMissing`.

### Jobs

- `JobRequest.upscaleFactor: UpscaleFactor?`. `JobRunner` (new `JobRunner+Upscale.swift`) for `.upscale`: needs the
  source (≥ `Compositor.minimumSourceSide` on each side, as every edit) and a factor; refuses before anything loads
  when width × height × factor² > `OutputLimits.maxPixels` (64,000,000, now shared: `ExtendGeometry.maxOutputPixels`
  refers to it) with `JobError.upscaleTooLarge(UpscaleFactor)`; `choosePlan(task: .upscale, kind: .upscale)`; the
  upscaler runs; the result is saved as it is (PNG metadata `task` `upscale`, `factor`, `variant`, `size`; no seed:
  0); history item with `upscaleFactor`, prompt empty.
- **Content limits (my call):** they judge the text a job is given; Upscale has none and makes nothing new, so
  `checkLimits` runs as for any job and refuses nothing. Open for review.
- No prompt styling: `ProfilePreset.styledPrompt` is not called for `.upscale`.

### Studio

- Edit picker: **Replace · Remove · Instruct · Extend · Upscale**. With Upscale chosen: no brush, no text field, no
  Style menu; two buttons **×2** and **×4** (labels "Two times larger", "Four times larger"), the first allowed one
  chosen when an image opens; a disabled one has its reason as help and accessibility hint ("The result would be
  over 64 megapixels."); the note "Will be W × H." The button **Upscale** (⌘↩) is enabled with an image, an
  allowed factor and the feature available.
- The result shows like other edits (keep it as the new image, or go back); "Upscaled ×2" is the canvas caption and
  history thumbnail label; **Edit this** opens it. Banner: the usual greyed-out message with Download.
- About lists the installed upscaler with its licence link (pinned upstream `LICENSE`,
  `xinntao/Real-ESRGAN@a4abfb2979a7bbff3f69f58f58ae324608821e27`) and the credit "© 2021 Xintao Wang". The README
  carries the BSD-3 notice in an Acknowledgements section.

## Edge cases

- **Too large:** a 4,001 × 4,000 photo has ×2 disabled (64.0 MP would be passed) and ×4 too; 2000² allows both
  (×4 = 64,000,000 exactly: allowed). Kept results that are already large disable the factors.
- **Tiny or thin images:** under 64 px on a side the edit is refused (`imageTooSmall`); a 64 × 2000 strip is padded
  to 256 wide in each tile and cropped back.
- **Alpha:** transparent areas keep their alpha (scaled), never get black fringes from premultiplied colour.
- **Cancel:** between tiles; nothing saved; the model stays loaded.
- **Damaged install:** a changed inner file or compiled file is caught by its stamp: the source is hashed again (the
  job's model check), the compiled cache rebuilt. A failed inner hash removes the marker; Download reinstalls from
  the kept zip (counted in full in "to download" though no network is needed if the zip still verifies).
- **Memory:** the guard refuses only on a Mac with under ~5 GiB free after freeing FLUX; the message is the usual one.
- **Core ML on the GPU path isn't used** (the spike saw contention with MLX and, for SAM, plan errors).

## Accessibility

The factor buttons are a labelled group ("Upscale by"), keyboard reachable, visible focus, disabled reason as hint;
⌘↩ runs Upscale; the result is announced like other edits. Five segments must fit the 900 × 600 window: the picker
labels stay single words.

## Screenshots

Debug state `upscale` (`IMAGEN_SCREENSHOT_STATE=upscale`, `IMAGEN_SCREENSHOT_IMAGE`, `IMAGEN_SCREENSHOT_FACTOR` =
`2` or `4`, default `2`): Edit with Upscale chosen. README image `docs/screenshots/upscale.png`, captioned "Upscale:
make the opened image two or four times larger."

## Not in scope

Other factors (×1.5, ×3), face restoration, denoise models (x4v3), choosing the upscaler, upscaling during Create,
Core ML on the GPU.
