# Adult mode on Z-Image Turbo: design (2026-12-22)

Approved by the owner on 2026-12-22 ("A", then "continue" on the proposed design). Built 2026-12-22 on the
`worktree-adult-mode` branch (plan `docs/superpowers/plans/2026-12-22-adult-mode.md`); the builder's rulings are in the
plan's ledger and listed in the merge report. Changes from this design: Remove, Extend and Upscale ignore an Adult style
(only Replace and Instruct are greyed out), and the feature is named "Adult content" in greyed-out messages.

## Intent

The owner wants imagen to make adult images (nude and erotic art) of **fictional adults**. FLUX.2 Klein can't: Black
Forest Labs filtered nudity from its training data and safety-tuned it, and swapping its text encoder changed nothing
(`2026-12-21-post-m1-spike.md`). The model research and the Z-Image spike (`2026-12-22-z-image-spike.md`) found one
model that fits imagen's rules: **Z-Image Turbo** (Tongyi-MAI, 6B, Apache-2.0, ungated, no safety tuning stated), run
through the MIT Swift MLX package `xocialize/z-image-swift`.

## Goals

- An **Adult content** switch in Settings → General, off by default; turning it on asks the user to confirm they are
  18 or older and that the content is for fictional adults only. Turning it off needs no confirmation.
- While on, the Style menu gets an **Adult** section with three styles: **Photo**, **Painting**, **Illustration**.
- Adult styles run on Z-Image Turbo, **text to image only**. Every other style stays on FLUX.2 Klein exactly as now.
- Z-Image is a catalog model like the others: listed in Settings → Models with its feature ("Adult styles"), size,
  recommended memory and Download/Remove; downloaded only when the user presses Download.

## Non-goals

- Z-Image for ordinary styles (option B, declined).
- Edit (Replace, Remove, Edit by instruction, Extend), reference images and Improve prompt with an Adult style.
  (Upscale of a finished image stays available as today: it never calls an image model or uses text.)
- Anime/manga adult styles (their training sources make minor-looking output more likely).
- LoRAs, Z-Image Base (CFG), NitroFusion2.
- Detecting real people's names in text (can't be done reliably; not promised).

## Anti-goals (a failure even if it works)

- Anything that weakens the hard limits: sexual content with minors is always refused; sexual or nude prompts are
  refused when a reference or edited image shows a face. Both stay on whatever the switch says.
- Any image input reaching Z-Image (that would allow sexual images of real people from their photos).
- Klein's behaviour changing for ordinary styles, or Z-Image being used for them.
- An adult style or adult UI visible while the switch is off.
- A network request other than the user's own Download press.

## Constraints

- imagen stays on **macOS 15+**. The upstream package declares macOS 26, but its core target (`ZImage`, ~2,100 lines,
  MIT) builds against macOS 15 unchanged (checked 2026-12-22).
- Swift 5 language mode, SwiftPM, lint limits (file 400 lines, type body 250, complexity 10), TDD, the repo's
  architecture rules (CLAUDE.md): jobs never download; the memory guard decides every load; SHA-256 checked before
  loading; the UI never names models outside Settings → Models, About and greyed-out messages; style presets never
  name artists, characters, studios or brands.
- Engine files are verified and allowlisted like FLUX's (`PipelineHost.unexpectedEntry`): only catalog files and
  imagen's markers in the component folders.

## Approaches

1. **Vendored copy of the package's core in the repo as a local package, platform lowered to macOS 15** (chosen,
   owner did not object). Keeps macOS 15, no fork to publish. Updates are a manual copy.
2. Depend on upstream and raise imagen to macOS 26: least code to own, but drops macOS 15 users for one optional
   feature.
3. A GitHub fork with the platform lowered: cleaner updates, but a new public repo (needs the owner) for little gain.

## Design

### Engine

- `Vendor/ZImage/` (new local package): the upstream `Sources/ZImage` sources at
  `f7c22ed92ac4e35dab0f9c110812f2dfa981150f`, unchanged, its LICENSE, a README line saying where it came from and
  the one change (`platforms: [.macOS(.v15)]`, only the `ZImage` library target). Its dependencies resolve to
  imagen's pins (mlx-swift 0.33.0, mlx-swift-lm 3.33.0, swift-transformers 1.4.0) plus `mlx-exact-conv-swift` and
  `mlx-profiling` (both xocialize, pinned by revision; check their licences when vendoring, and vendor them too if
  either declares macOS 26 or has no permissive licence). The upstream `MLXZImage` wrapper, CLI and tests are not
  copied.
- `Sources/ImagenEngineZImage/` (new target): `ZImageEngine` (an `ImageEngine`; create only; anything else throws),
  with a host like `PipelineHost`: one job at a time, the model kept loaded between runs, `heldModel()` /
  `releaseMemory()`, cancel between steps, every catalog file checked before loading, the component folders
  allowlisted. Turbo, 8 steps, guidance 0, the job's seed; the DiT quantized at load per variant (int4 / bf16).
- `RoutingImageEngine` (ImagenCore): routes by `variant.engine` (`flux2` → the MLX engine, `zimage` → the Z-Image
  engine); `heldModel()` reports whichever holds a model, `releaseMemory()` frees both. `AppServices` builds it, so
  `JobRunner` keeps one `ImageEngine`. Improve stays FLUX-only.

### Catalog and selection

- New engine `zimage` in `ModelCatalog` with components transformer / vae / textEncoder (+ tokenizer and scheduler
  files with them), pinned to `mlx-community/Z-Image-Turbo-bf16` @ `0855b22d6384adae91cc365621c7c8f12c602070`, every
  file's SHA-256 (from the Hugging Face LFS ids, checked against the downloaded files) and size.
- Two variants sharing those files: `zimage-turbo-q4` and `zimage-turbo-bf16`, task `create` only, a new catalog
  flag marking them adult (`adult: true`) so `ModelSelector` uses them for Adult styles only and never for others,
  and FLUX variants never for Adult styles. Measured peaks per side (`scripts/measure-zimage-peaks.sh`, one process
  per cell, the higher of two runs + the spread margin, as for Klein 9B). Recommended tier from the peaks
  (`WorkSizes.recommendedTier`); expected: q4 from Medium (32 GB), bf16 from Large (48 GB).
- Work sizes for Adult styles: 768 / 1024 / 1024 / 1536 by tier (capped by measured peaks).

### Styles and settings

- `StyleGroup.adult` with family `.photo` for Photo and `.art` for the other two (only Remove/Replace use family, and
  they are off for adult styles); `Style.adultPhoto`, `.adultPainting`, `.adultIllustration` (raw values stored,
  never renamed). Presets in `ProfilePreset` each state "adults over 25" and name no artists, brands or people.
- `AppSettings.adultContent` (Bool, default false). The Style menu hides the Adult section while it is off; a stored
  adult style with the switch off falls back to `Style.defaultStyle` (also for "Use again" of an adult history item).
- The confirmation is a sheet in Settings → General: "I am 18 or older, and I'll use this only for fictional
  adults." with Cancel / Turn On.

### Feature availability and studio

- With an Adult style chosen: the reference strip, Improve and Edit mode's tools are greyed out with a short reason
  ("Adult styles make images from text only."). References already added stay listed but greyed, and are not sent.
  Edit tasks never take an Adult style (the edit toolbar's style list leaves the Adult section out). The job request
  carries no image input, and `JobRunner` refuses an adult variant with any image input (defence in depth).
- Generate with an Adult style and no installed Z-Image: the usual greyed-out banner with Download.
- History: adult items behave like others; "Use again" restores an adult style only while the switch is on.

### Content limits

- Unchanged and always on. The minor term list already holds "loli", "lolita", "shota"; add any common terms the
  builder finds missing (e.g. "petite" is *not* added: it is an ordinary adult word). Tests show an adult prompt with
  a minor term is refused with every Adult style.

## Left to the builder

- Exact preset wording (adult, tasteful defaults; no artist names).
- How the vendored package is laid out and pinned, within the constraints above.
- Peak measurement script details.
- Whether `RoutingImageEngine` or a second `engine` parameter on `JobRunner` is cleaner once in the code.

## Builder check answers (2026-12-22)

- **Switch off hides the model too** (my call): Settings → Models lists Z-Image only while Adult content is on; turning
  it off frees Z-Image's memory if it is held and cancels a running Z-Image download. History keeps adult items (they
  are the user's own files), but "Use again" on one restores its prompt with the default style and says "Adult
  styles are off in Settings." About lists Z-Image's licence always (it ships in the app's code).
- **One variant, not two** (my call, the Klein 9B lesson): `zimage-turbo`, the bf16 files, DiT quantized to int4 at
  load on every tier (the spike found int4 sharp). One row, one Remove, one set of peaks.
- **Macs where it doesn't fit** (my call): the same as other features: with the switch on, the Adult section shows,
  greyed out with the memory reason, below the recommended tier; on an unsupported Mac it is greyed out like
  everything else. If the measured peaks don't fit a tier at any size, that tier's Adult styles are greyed out.
- **Dependencies**: checked in the spike: `ZImage` built against macOS 15, and beside flux-2-swift-mlx 3.2.0 in one
  graph (mlx-swift 0.33.0, mlx-swift-lm 3.33.0, swift-transformers 1.4.0). If a pin conflicts, vendor the small
  helper package too; never change flux-2-swift-mlx's pin.
- **Peaks** are measured on the owner's 64 GB Mac (peaks are bytes, not tiers; the tiers follow from them), one
  process per cell, as for Klein 9B. No provisional peaks.
