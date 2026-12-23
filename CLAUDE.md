# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A simple local AI image generator and editor for Apple Silicon Macs: text to image (Generate Image)
with one Style menu (`Style`, 38 in all, in `StyleGroup` sections, one model), and editing an opened image
(Replace and Remove with a brush mask or click-to-select with SAM 2.1 Tiny on the Neural Engine, Edit by instruction, Extend to a wider/taller/square/zoomed-out canvas, Upscale
×2/×4 with Real-ESRGAN on the Neural Engine), up to three reference images in Generate Image, and
✨ Improve prompt (rewrites the description with the installed model's text encoder). Settings → Models lists every catalog model (features,
size, recommended memory, Download/Remove) and recommends one for the Mac; features without an installed model are
greyed out with a banner that offers the download. The app picks each job's model and size itself. An optional Uncensored
content switch (Settings → General, off, confirmed when turned on) adds three Uncensored styles that run on a second
engine, Z-Image Turbo, from text only. Public and open source (GPL-3.0-or-later code since 2026-12-22, MIT before; the owner switched so GPL engines can be
used); images are for non-commercial use.

Project type: Swift / macOS app. Created 2026-12-21. **The approved design is
`docs/superpowers/specs/2026-12-21-imagen-design.md`**: read it before planning or building.
Keep this file up to date as the project takes shape.

## Commands

```sh
swift run           # opens the app window (or: claude-update)
swift run Imagen --version   # prints "imagen <version>" and quits before any UI
swift build
scripts/release.sh --dry-run # release/imagen.app (ad hoc signed) + unsigned DMG, then checks them; no network after the packages are fetched
scripts/release.sh --identity "Developer ID Application: <Name> (<TEAMID>)" --notary-profile <profile>
                             # the owner's signed, notarized release (never run it without being asked)
scripts/make-icon.sh         # redraws the placeholder Resources/AppIcon.icns
```

Packaging: `Resources/Info.plist` (bundle id `io.github.jozeta.imagen`; the script fills in the version from
`VERSION`), `Resources/imagen.entitlements` (hardened runtime, no exceptions), `Resources/AppIcon.icns`. The app
carries SwiftPM's resource bundles, including `mlx-swift_Cmlx.bundle`, in `Contents/Resources/`. The hidden
`--self-check` flag runs a tiny MLX sum on the GPU, prints `mlx ok` and quits; the dry run uses it to prove the
packaged app finds its shaders.

Tests:

```sh
swift test
swiftlint           # if installed (brew install swiftlint)
IMAGEN_MLX_TESTS=1 swift test --filter MLXSmokeTests   # GPU tests, need installed models
IMAGEN_MLX_TESTS=1 swift test --filter StudioGPUTests  # Create end to end through StudioState
IMAGEN_MLX_TESTS=1 swift test --filter ReferenceImproveGPUTests  # references + Improve through JobRunner (r2-* outputs)
scripts/measure-9b-peaks.sh   # Klein 9B peaks, one process per cell (needs 9B installed); prints catalog JSON
scripts/measure-zimage-peaks.sh  # Z-Image peaks, two processes per side (needs Z-Image installed; IMAGEN_MODELS_ROOT)
IMAGEN_MLX_TESTS=1 IMAGEN_MODELS_ROOT=<folder> swift test --filter ZImageGPUTests/testMakesAnImage  # one 768² image
IMAGEN_MLX_TESTS=1 IMAGEN_CHECK_SOURCE=<photo> swift test --filter ExtendGPUTests  # Extend layouts, x-* outputs
IMAGEN_MLX_TESTS=1 swift test --filter UpscaleGPUTests  # Upscale on the ANE through JobRunner (u-* outputs); skips
                    # unless the upscaler is installed; run the two testPeakAt64MP* tests alone (process-wide peak)
IMAGEN_MLX_TESTS=1 swift test --filter SelectGPUTests  # SAM on the ANE through JobRunner (s-* outputs); skips unless
                    # SAM is installed; IMAGEN_CHECK_SOURCE + IMAGEN_CHECK_POINT click a photo; run testPeak alone
IMAGEN_MLX_TESTS=1 IMAGEN_CHECK_SOURCE=<lighthouse> swift test --filter SelectRemoveGPUTests  # click + Remove/Replace
```

README screenshots (debug builds only; release builds don't contain it): `IMAGEN_SCREENSHOT_STATE` = `edit-mask`,
`edit-empty`, `no-models`, `done`, `styles`, `create-references` (`IMAGEN_SCREENSHOT_REFERENCES`, `:`-separated),
`improve` (`IMAGEN_SCREENSHOT_ORIGINAL`), `extend` (`IMAGEN_SCREENSHOT_LAYOUT`, an `ExtendLayout` raw value, default `wider`)
`upscale` (`IMAGEN_SCREENSHOT_FACTOR`, `2`/`4`, else ×2) or `select` (`IMAGEN_SCREENSHOT_POINTS`, `x,y` fractions
`;`-separated, `+`/`-` prefix to add/take away; runs the installed SAM, no job) opens the window in that state without starting a job (`ScreenshotScene`),
with `IMAGEN_SCREENSHOT_IMAGE`, `IMAGEN_SCREENSHOT_PROMPT` and `IMAGEN_SCREENSHOT_STYLE`; `IMAGEN_SCREENSHOT_SETTINGS`
(`general`/`models`) also opens Settings on that tab; capture only the app window (`screencapture -o -l <id>`). To keep
the owner's defaults, history and models untouched, run a copy of the binary under another name (its own defaults
domain) with `CFFIXED_USER_HOME=<scratch home>` (hard-link model files into it for an "installed" look). Set the tier with `IMAGEN_FORCED_TIER`, never a `-forcedTier`/`-tier` launch argument, and
don't let a screenshot instance save settings or a moved window frame into the owner's defaults. cfprefsd still writes
the copy's own domain to the real `~/Library/Preferences/<copy name>.plist` despite `CFFIXED_USER_HOME`: `defaults
delete <copy name>` afterwards.

Swift tools 6.0 (Xcode 16+); all targets build in Swift 5 language mode. `swift build` compiles MLX's
Metal shaders too (`.build/out/Products/<Config>/mlx-swift_Cmlx.bundle`, which a packaged `.app` must
ship); no `xcodebuild` needed. GPU tests: `IMAGEN_MODELS_ROOT` overrides the models folder; the
Replace/Remove check also takes `IMAGEN_CHECK_SOURCE`, `IMAGEN_CHECK_MASK`, `IMAGEN_CHECK_OUTPUT`.

## Layout

- `Package.swift`: SwiftPM manifest (macOS 15+, required by flux-2-swift-mlx)
- `Sources/Imagen/`: the SwiftUI app (views only, no model logic): `ImagenApp` makes the one `AppServices` and the
  studio window, the About window (replacing the standard panel) and the `Settings` scene; `--version` exits in its
  `init` before any UI. `Views/` holds `StudioView` and its parts (`FeatureBanner`: a greyed-out feature's message
  with Download / Open Settings), `SettingsView` (General and Models tabs; `AccountSettingsSection` is General's Hugging Face token; `ModelsSettingsView` is the models
  table; `SettingsNavigation` picks the tab, never saved), `AboutView`;
  `ReferenceStrip` (numbered reference thumbnails over the prompt bar, `AddImagesPanel`), `PromptBar` (Add images…, ✨ /
Stop inside the field, the ⌘Z way back); `DesignSystem/LadaGlass.swift` is the copied Låda Glass file
- `Sources/ImagenCore/Account/`: the optional Hugging Face token (see Architecture rules)
- `Sources/ImagenCore/App/`: `AppServices` (one of each service, kept in line with `AppSettings`: rebuilds the
  `ModelStore`/`ModelDownloader`/`JobRunner` when the models folder changes, only while no job runs; the runner when
  the output folder or chosen tier changes; each job takes the runner current when it starts; one `MLXImageEngine`
  and `HistoryStore` for the app's life; models folder precedence `IMAGEN_MODELS_ROOT` > setting > default; the
  user's downloads (`download`/`cancelDownload`, progress in `downloads`, one downloader per models folder; refused
  while a job runs; removals and folder changes wait for downloads); pushes `FeatureAvailability` into the studio
  whenever the installed models or the tier change),
  `AppSettings` (`UserDefaults`-backed), `AppVersion` (bundled `Resources/VERSION`, which must equal the repo's
  `VERSION`: `testVersionMatchesRepoFile`), `StudioState` (the window's observable state: phases, which features
  are available, history, the opened image, its brush strokes and the edit result; one thing at a time: a job, a check or
  an Improve, since `JobRunner` is a re-entrant actor; stored state is `public private(set)` except what the
  extension files set (`references`, `referenceMessage`, `isImproving`, `improveMessage`, the Extend/Upscale/Mask/Select
  state, and for `StudioState+History` (refresh, show, Remove from History / Move to Trash) `phase`, `history`,
  `shownPrompt`, `steppedDown`, `largestSide`, `historyNote`, `editResult`; the entry is removed before the file is
  trashed, and Open/Share/Copy Image/Move to Trash act only on `HistoryItem.isPlainImageFile`: history.json is
  untrusted), which are `public internal(set)`; only an untouched improvement keeps `originalPrompt`), `StudioState+References` (add/remove/reorder, files through
  `loadImage`, "Use again" loads history copies the same way), `StudioState+Improve` (streams into `prompt`, Stop or
  any failure restores the user's text, one-level ⌘Z; `AppFeature.improve` follows Generate Image's availability),
  `StudioState+Extend` (`extendLayout`, the first layout the image allows at `extendSide`, the tier's `.extend` side
  that `AppServices` keeps current; a chosen layout survives a tier change while it still fits; no strokes or text
  needed; an empty prompt shows "Extended to 16:9" and the history item keeps its `layout`), `StudioState+Upscale`
  (`upscaleFactor`, the first factor the image allows within 64 MP, re-picked for every newly opened or kept image; no
  text, strokes or style; shows "Upscaled ×N", the history item keeps its `upscaleFactor`),
  `StudioState+Mask` (brush strokes and selections as `MaskLayer`s in one undo stack, 100 levels, titles "Undo Brush
  Stroke"/"Undo Selection"/"Undo Clear"), `StudioState+Select` (`maskTool` `.brush`/`.select`, saved; a click replaces,
  Shift adds, Option takes away; `selectSubject` via `SubjectPoint`; Next outline; the warm-up encodes once per
  `imageKey` on Replace/Remove with Select chosen, cancelled by a job or an open; the keyboard crosshair),
  `StudioState+Screenshots` (debug staging through `stageFinished`/`stageSource`) and `StudioState+Text` (error
  copy, notes, captions, the greyed-out feature messages). `Imaging/CanvasGeometry` maps view points
  to image pixels (aspect-fit, then `CanvasZoom`: 1–16×, the offset clamped so the image covers the view on a larger
  axis) for the brush; `StudioState+Zoom` keeps the zoom (reset to fit for another image or image size; each canvas has a
  token, so one leaving late never clears the next) and
  `Views/CanvasZoomSupport` feeds it pinch, ⌘-scroll and two-finger scroll (an `NSEvent` scroll monitor that acts only in its own window, under the pointer) and shows
  the zoom buttons; switching edits empties `editPrompt` (`editTaskChanged`)
- `Sources/Imagen/ImagenApp.swift`: also the `AppDelegate` that opens files from Finder and the command line
  (AppKit's own handling of command-line files is off: it would launch with no window)
- `Sources/ImagenCore/`: logic, kept out of the views so it can be tested without a GPU. Planned:
  `HardwareProfile` (RAM → tier), `ModelCatalog` (bundled JSON, pinned revisions + SHA-256),
  `ModelSelector` (style × task × tier × installed models → model variant: the core rule), `FeatureAvailability`
  (`AppFeature` → available(variant) / unavailable(noModel(recommended) | unsupportedMac | notAvailableYet); a new
  feature is an `AppFeature` case with its task, and a model supports it when its catalog `tasks` list that task),
  `ModelTable` (Settings → Models rows: features, sizes, recommended tier from `WorkSizes.recommendedTier`, badges,
  action incl. `needsAccount` for a gated model's `needsAccount` catalog flag while no one is signed in, and its
  "Needs account" badge), `StyleGroup` (a Style menu section,
  with its `StyleFamily`: photo / art / text) → `Style` (a new case won't compile without a section, name and preset in
  `ProfilePreset`; every Text-section style carries lettering; raw values are stored, never rename one),
  `DownloadManager`, the `ImageEngine` protocol, `Mask` and mask compositing; `Imaging/ExtendLayout` (`ExtendGeometry`:
  the layouts, the work canvas and passes, the final size), `Imaging/ExtendCanvas` (the grey-noise canvas, the mask
  and pasting the original back), `Engine/EngineWork` (an edit's one or more engine runs); `Upscaling/` (`UpscaleFactor`,
  `OutputLimits`, the `UpscaleEngine` protocol, `UpscaleTiling` + `TileUpscaler`: 256-px tiles with 32-px blended
  bands, rows blended across then down, ×2 = each ×4 tile halved with Lanczos, alpha kept apart;
  `CompiledModelCache`, one `.imagen-compiled-<name>` sidecar per package); `Segmenting/` (`SegmentEngine`,
  `SegmentGeometry`: image ↔ 1024² encoder ↔ 256² logits, `RegionMask`: three outlines + scores, the best one chosen,
  its largest component around the click, rasterized with `dilation(forLongSide:)` = clamp(0.004 × side, 3, 12));
  `Imaging/MaskLayer` (`.stroke` or `.region(_, erases:)`, rendered in order by `Mask.render`), `Imaging/MaskShaping`
  (grow, shrink, blur, feather inside), `Imaging/ColourMatch` (+ `SmoothFill`, push-pull), `Imaging/ExtendSeam`,
  `Imaging/ObjectNamer` (Remove's name for the brushed area: Vision `VNClassifyImageRequest`), `Imaging/SubjectPoint`
  (Vision objectness saliency → the click point for Select subject); `Download/ZipDirectory` (the zip's directory and local records checked), `ZipExtractor`
  (imagen's own unpacking) and `Unpacker` (check, extract, walk, hash, atomic swap)
- `Sources/ImagenEngineCoreML/`: `CoreMLUpscaleEngine` (the `UpscaleEngine` on Core ML; one instance app-wide;
  `UpscaleHost` runs one upscale at a time and keeps one model loaded; `.cpuAndNeuralEngine`, reloading once with
  `.cpuOnly` if the Neural Engine fails) and `CoreMLTileModel` (checks the model's input/output shape on load);
  `CoreMLSegmentEngine` (the `SegmentEngine`; one instance app-wide), `SegmentHost` (an actor with a FIFO gate: compiles
  the three packages one by one, keeps them loaded and the current image's encoding by key), `CoreMLSAMModels` (the
  encoder, prompt encoder and decoder, I/O checked on load, outputs read through their strides; `FallbackSAMModels`
  reloads a failing part `.cpuOnly` once), `EncoderInput` (1024² 32BGRA sRGB, the image stretched over grey 128)
- `Sources/ImagenEngineZImage/`: `ZImageEngine` (the `ImageEngine` on the vendored `Vendor/ZImage` core, Uncensored styles
  only, text only), `ZImageHost` (one pipeline, one job at a time; refuses a variant whose folders hold anything but the
  catalog's files, `ModelFolderCheck`, and any AppleDouble `._*.safetensors`, found with `readdir` since Foundation's
  listings hide `._` names and the core loads every `*.safetensors` in a folder), `ZImagePackageDriver` (the only file
  that calls the core); `ImagenCore`'s `RoutingImageEngine` sends Z-Image variants there and everything else (and
  Improve) to FLUX, freeing the other's kept model first. `Vendor/ZImage`: z-image-swift's core copied unchanged with
  its platform lowered to macOS 15 (`Vendor/ZImage/README.md`)
- `Sources/ImagenEngineMLX/`: `MLXImageEngine` (the `ImageEngine` on flux-2-swift-mlx; one instance
  app-wide). `PipelineHost` keeps one pipeline loaded per variant, runs one job at a time, checks
  every model file is installed before the package is touched; cancel sets a flag, the step callback unloads on
  the generation's own path, and the host awaits a full unload before the next job;
  the host refuses a variant whose model folders hold anything but the catalog's files and imagen's own markers
  (`.imagen-complete`/`.imagen-failed`), `.partial` files and macOS's own (`.DS_Store`, `._*`, as plain files);
  listed files must be regular files and listed folders real folders, never links (`PipelineHost.unexpectedEntry`, `MLXEngineError.unexpectedFile`: the package picks files by what a
  folder holds: every `flux-2-klein*` weights file, a `model.safetensors` first, a `mlx-prequantized/` export, a `vae/`
  subfolder). The downloader never removes old files, so a catalog change that renames or drops a FLUX component's
  file must also give that component a new `installPath` (else installed copies are refused for the leftover); `PackagePipeline` is the only file that
  calls the package
- `Tests/ImagenCoreTests/`, `Tests/ImagenEngineMLXTests/` (engine logic with a fake pipeline, plus the
  opt-in GPU tests in `MLXSmokeTests`, `StudioGPUTests`, `ReferenceImproveGPUTests` and `ExtendGPUTests`),
  `Tests/ImagenEngineCoreMLTests/` (the Core ML engines with fake models, and the opt-in `UpscaleGPUTests` and
  `SelectGPUTests`; `ModelRootLink` hard-links installed files into a temporary models folder), and the opt-in
  `SelectRemoveGPUTests` in the MLX tests
- `docs/superpowers/specs/`: approved designs

## Architecture rules

- The studio never asks the user to pick a model. It asks for a task with a style; `ModelSelector` picks the model
  among the installed ones (the tier's own if installed, else smaller installed ones, then larger ones the memory
  guard may turn down) and `ImageEngine` runs it. Model names appear only in Settings → Models, About and the
  greyed-out feature messages.
- Jobs never download: models download only when the user presses Download (Settings → Models or the studio's
  banner); a job without an installed model is `JobError.modelMissing` (the UI greys such features out first). Engine packages stay swappable behind that protocol.
- Engine: `flux-2-swift-mlx` 3.2.0 pinned `exact:`; FLUX.2 Klein 4B (q4 / q8 / bf16 by tier, the recommended model)
  and the optional, gated FLUX.2 Klein 9B (one variant `flux2-klein-9b-q8`, catalog `family: klein9B`: the bf16 weights
  quantized to 8-bit at load, Qwen3-8B 8-bit; a bf16 twin on the same files was dropped: removing either freed nothing).
  FLUX catalog variants outside `WorkSizes.variantLadder` are larger models (the upscaler, another engine, is not): `WorkSizes.recommendedTier(for:)` is the
  smallest tier where all its work fits at full size (see below); tiers from there list it
  (`largerModelIDs`), preferring it over 4B once installed; never recommended; used only at the tier's full size
  (`Selection.fullSizeOnly`: if it doesn't fit there the guard judges 4B from the full size; a 9B-only Mac steps 9B
  down). Its peaks are measured (`scripts/measure-9b-peaks.sh` → `Klein9BPeakTests`, one process per cell, the higher
  of two runs; `Klein9BCatalogTests`), each cell the higher run + the runs' difference), which recommends
  and lists it from Large (48 GB): `recommendedTier(for:)` needs every kind with peaks to fit at the tier's full size
  with headroom + `WorkSizes.spreadMarginBytes` (the largest observed run-to-run spread, 2.6 GB; ladder variants keep
  their tiers). Improve's selection carries `fullSizeKind`/`fullSizeSide` (Generate Image at full size, reference work
  when references come with it: `select(improving:)`), so 9B's
  encoder rewrites only when 9B would make the image; `provisionalPeaks` ("Memory use estimated")
  stays for a future unmeasured model. Pins and peaks: `docs/superpowers/specs/2026-12-22-klein-9b.md`.
  Never let the package download anything itself; always set `compositeOnOriginal: true` for masked edits.
  Pinned files and measured peaks: `docs/superpowers/specs/2026-12-21-engine-spike.md`.
- Gated models (catalog `needsAccount`) only with the user's own Hugging Face token: `Account/` holds
  `HuggingFaceToken` (validated `hf_` + 20–200 ASCII letters/digits, redacted descriptions), `TokenStore`
  (`KeychainTokenStore` over `KeychainAPI`: data protection keychain with update-in-place; the login keychain only on
  `errSecMissingEntitlement`, where each save deletes and adds a fresh item; delete clears both; `InMemoryTokenStore`
  for tests and screenshot runs; writes, migration and the status reads after them run on the account's serial queue, off the main actor;
  a download's `tokenProvider` read runs on its own and only reads), `HuggingFaceWhoAmI` (the Save check, no redirects) and
  `HuggingFaceAccount` (`AppServices.account`; `.unknown` until `refresh()` reads the store off the main actor, never
  at launch; each Save/Remove is a new generation, so a late check changes nothing). `ModelDownloader` sends
  `Authorization: Bearer` only for a `needsAccount` variant and only to `https://huggingface.co`; `FileTransfer`
  keeps it on a redirect only within huggingface.co; a 401/403 from huggingface.co there is `DownloadError.needsAccess(repo:)`, or `.needsSignIn` when no token
  could be read; from the CDN it stays `.badStatus`. The default download session is ephemeral (no cache, cookies or
  credentials). Unit tests
  never touch the real Keychain or network; the token never goes to defaults, files, logs or error text.
  The model catalog ships with the app; it is never fetched live. Verify SHA-256 before loading: at download
  and when a models folder is first used (`ModelCheck`); the `.imagen-complete` marker stamps each verified file's size
  and modification date, and a file whose stamp no longer matches is hashed again before it counts as installed.
- The only network traffic is model downloads and the optional Hugging Face token check
  (`huggingface.co/api/whoami-v2`) when the user presses Save in Settings → General (reasoned SEC-3P-1 waiver in
  `.claude-standards`). Removing the token cancels running downloads of `needsAccount` models.
- Memory guard: never load a model that won't fit in free memory; use a smaller work size first
  (… → 1024 → 768 → 512), then a smaller variant, or stop with a message. Peaks are for a fresh load, so when the
  engine holds a model from the previous job (`ImageEngine.heldModel()`: variant, models folder, bytes; the host answers
  after any run in progress and a cancelled run's unload, so `JobRunner.guarded` asks it before reading free memory),
  `ImageEngine.releaseMemory()` frees it and the guard decides
  again when the decision doesn't reuse it (no plan, another variant or models folder) or the guard, given its bytes
  back, would make a different plan (`JobRunner.worthReleasing`). A model the job reuses as decided stays loaded. Remove is judged as instruct work (`JobRequest.workKind`). Work sizes per tier: small 768, medium 1024, large
  1536 create / 1024 edits, xlarge (64 GB+) 2048 create / 1536 edits; every Text-section style (lettering, incl. Logo / icon,
  Sticker, Poster) 1024 max everywhere; Remove takes no text and no style ("remove the <`ObjectNamer` name>", else "remove the object"); Replace never
  sends a style's own look (`ProfilePreset.replaceLook`: Photo styles `photoReplaceLook`, Black & white
  `monochromeReplaceLook`, every other style `drawnReplaceMatch` "same art style, line work and colours"; Replace
  spike of 2026-12-22: "typography" or no match words made a photo-real object in a cartoon, the drawn match made a
  photo's object a drawing, a neutral match was too weak for a cartoon, a reference image of the crop copied back
  what was brushed over, and scene looks such as a blurred backdrop don't fit a blended crop). Style presets never name artists, characters, studios or brands (a test checks). Create with 1–3 reference images is its own work kind (`.reference`, measured peaks
  in the catalog; q8/bf16 at 768 and 512 reuse their 1024 peak, a conservative unmeasured value): 768 / 1024 / 1024 /
  1536 by tier, each reference scaled to ≤ 0.5 MP (`ReferenceScaling`) by the job, which keeps its own copies. A size
  with no peak for a variant is skipped; when only that lowers the size, the guard says `.largestMeasured` and the
  studio notes "Made at N × N, the largest size for this model", not "made smaller to fit free memory".
  Settings → Tier: Automatic (default, this Mac's tier) or any tier, higher allowed with a warning; a Mac under 16 GB
  stays unsupported. Debug builds: `IMAGEN_FORCED_TIER` overrides it for one launch, never saved.
- Replace/Remove regenerate only the masked region and composite it back at full resolution (spike of 2026-12-22 on the
  owner's photos). Remove is always an instruct edit of the crop (filling the hole with RePaint left a ghost of the
  object, pre-filled or not); `JobRunner+Remove` names the brushed area first (`objectNamer`, injectable) and runs
  the content limits on the named request (the name counts as typed text). Remove never undresses: a human body or face found anywhere in the
  image (Vision) that overlaps the brushed area, a failed search, or any trusted label for a person, garment or body
  part (`ObjectNamer.isPersonLabel`) makes it "remove the person" (`ObjectNamer.decide`). The engine
  gets Replace's mask as given: `PipelineHost` no longer blurs it (σ = w/30 spread the object past the brush, half
  made at its edge). `EditInput` blends Replace with the mask feathered inside the brush only (2 % of the crop's
  short side) and Remove with it grown by its feather (4 %) and feathered outward; before blending, `ColourMatch`
  takes out the model's low-frequency colour drift measured around the blend mask (differences over 24 levels are
  content and left out). Extend's `ExtendCanvas.finish` tones the strips to the photo along each seam first
  (`ExtendSeam`, up to 48 levels, fading across the strip).
- Extend (`.extend` task and work kind, its own catalog peaks; work sides 768 / 1024 / 1024 / 1536 by tier, the work
  canvas's longer side): the source is scaled to the work canvas, placed on SplitMix64 grey noise (mean 128, σ 32,
  the job's seed), the mask is 255 over the new strips with a 32 px ramp into the image on growing sides only, and
  `Flux2MaskedInpaintingChain` runs with the source as a reference (`useImageAsReference: false`), strength 1,
  `compositeOnOriginal: true`, `.replace`. Zoom out is two passes (left/right, then top/bottom on pass 1's output),
  one memory-guard plan for both. The result is scaled to the original's scale (≤ `ExtendGeometry.maxOutputPixels`,
  64 MP, so its PNG stays under `ImageLoader.defaultMaxBytes`) and the original pasted back byte-identical
  (`ExtendCanvas.finish`). A layout under 2 % growth, a work source under 64 px on its short side, any model canvas
  (Zoom out's first pass is as tall as the source) under 256 px on its short side at the work side
  (`canvasTooThin`), or a source under 64 px is unavailable with its reason.
- Click-to-select: the third engine, `coreml-segmenter` (SAM 2.1 Tiny / Base+ / Large, Apple's Core ML packages, plain
  pinned files; peaks from `SelectGPUTests/testPeak` with `IMAGEN_SELECT_VARIANT`, highest of three lone runs, × 1.25
  over 0.4 GiB, else 0.5 GiB);
  `select` is a task and a sizeless work kind (one measured peak, `side: 0`) but never a job: `JobRunner.select` and
  `prepareSelection` run the memory guard (for a click: decide first, and only when the plan doesn't fit free FLUX's
  kept model and the upscaler, then decide again, so a click never waits for a FLUX run) and the segmenter, write
  nothing and add no history. Every other job and Improve first awaits `SegmentEngine.waitUntilIdle()` (the host's
  gate: every warm-up or click ahead, cancelled ones included, has returned), so FLUX never loads beside SAM. `AppServices` counts clicks and warm-ups in the runner slot (a download during one says
  "Try again in a moment."). A missing model refreshes the installed list and greys the tool out. Regions reach the
  job as `MaskLayer`s rendered at full size (dilated), so Replace/Remove are unchanged.
- Uncensored mode (`docs/superpowers/specs/2026-12-22-adult-mode-design.md`): `AppSettings.adultContent` (off; Settings →
  General's `AdultContentSettingsSection` asks "I am 18 or older, and I'll use this only for fictional adults." only
  when turning it on). `StyleGroup.adult` (Uncensored photo, Uncensored painting, Uncensored illustration; raw values stored) shows in the Style menu
  only while it is on (`menuGroups(adultContent:)`; the edit toolbar uses `editGroups`, never Uncensored); a stored or
  "Use again" Uncensored style with it off is `Style.defaultStyle` ("Uncensored styles are off in Settings."). With an Uncensored
  style: `currentFeature` is `AppFeature.adult` ("Uncensored content"), Generate sends no references (kept, greyed),
  references are greyed with `adultBlockReason`, Improve runs on FLUX's encoder (planned as the default style,
  Uncensored instructions in `PromptImprovement`, no references), Instruct is greyed, Replace only on a stamped image (Provenance below), and Remove/Extend/Upscale
  ignore it (`editStyle` = the default style). Uncensored extras (`StudioState+AdultExtras`, `AppServices+AdultExtras`):
  `SavedCharacter` (name ≤ 40, description ≤ 500, ≤ 50 in `AppSettings.characters`, checked by the limits with
  `sexualContext` when made and when read back; no seed), `PromptDetails` (no age/body/school words, a test checks),
  `blurAdultThumbnails` (on; `revealed` is the session's), More like this (Use again + Create, no references), Avoid
  (`AvoidChoice`: fixed look phrases, never free text and never age or body words, a test checks; offered and sent only
  while `avoidApplies`, the style among `FeatureAvailability.steeredStyles`, those whose selection, first pick or fallback, holds a model with guidance; session-only;
  `EngineRequest.avoid` → `ZImageHost.negative`, ignored by models without guidance). `JobRunner+Limits.checkInputs` refuses an Uncensored style with references
  or a task but Create and Replace (`JobError.adultTextOnly`), and Replace on an unproven image (`adultNeedsImagenImage`). Catalog: one variant `zimage-turbo` (`engine: zimage`,
  `adult: true`, q4 = the bf16 DiT quantized to int4 at load, 8 steps, `tasks: [create]`; `zimage-turbo-bf16` on
  the same component leaves it at bf16 (`ZImageFolders.transformerBits`), measured with `IMAGEN_ZIMAGE_VARIANT`,
  recommended from 64 GB; 8-bit measured slower than bf16 at the same memory and was left out; twins on the same
  components go together on Remove, `ModelStore.twins`, unless another model keeps the files: `ModelStore.keepers`,
  row action `.usedBy`), work sides 768 / 1024 /
  1024 / 1536 by tier, measured peaks (`scripts/measure-zimage-peaks.sh`), recommended from Large (48 GB): the bf16 load before int4 quantization sets the peak (31 / 43 / 53 GB). Settings →
  Models lists it only while the switch is on; turning it off cancels its download and frees its kept model.
- Model quality (`ModelQuality`, catalog `quality`: good / better / best, every bundled variant has one; Settings →
  Models shows ★ to ★★★; `ModelTable.betterInstalled` notes an installed model with action `.remove` that a higher-ranked
  installed one of the same engine and kind, doing all its tasks, replaces for every task and style on the tier): among installed variants of another engine than FLUX, and among Uncensored ones,
  `ModelSelector.byQuality` tries those meant for the tier or less best first, then larger ones smallest first; such a
  model is "Recommended" only when it is the one picked with nothing installed (SAM 2.1 Large). The FLUX ladder keeps
  its own order.
- Provenance (feature 10, `docs/superpowers/specs/2026-12-22-uncensored-edits-design.md`, "As built"): `Provenance/`
  (`ProvenanceStamp`: HMAC-SHA256 over the RGBA8 sRGB pixels with this Mac's key, metadata `provenance`; `claimKey`
  `provenance-claim` marks a derived image that proves nothing; `KeychainProvenanceKeyStore`, same keychain path as the
  token, the app's runner only, `InMemoryProvenanceKeyStore` for screenshot runs; tests never touch the Keychain: a
  runner without a store proves nothing). `JobRunner+Provenance`: `proven` sets `sourceIsProven` on the job's own copy;
  Uncensored output and edits of a proven image are stamped; `JobRequest.claimsProvenance` (a stamp claim on the source,
  a stamped reference, proven) makes the job sexual context and puts the mark on its output when it isn't stamped; only
  the face exemption (`checkLimits` skips the opened image's faces) needs the proof. Uncensored Replace: proven source
  only (`adultNeedsImagenImage`), `workKind` `.replace` (its own measured catalog peaks), Z-Image image to image
  at `ZImageHost.replaceStrength` 0.8; the studio offers it with `editAllowsUncensored` (Uncensored content on, a real
  stamp on the file, Replace).
- More Uncensored models (`docs/superpowers/specs/2026-12-22-more-uncensored-models.md`): `zimage-base` (Tongyi-MAI
  Z-Image, q8, 28 steps, catalog `guidance` 4 → CFG with `ZImageHost.negativePrompt`, its own scheduler, shift 6) and
  `zimage-beyond-reality` (q8, 8 steps, `photoOnly`: Uncensored photo only). Each lists Turbo's component first (the
  text encoder, VAE and tokenizer are byte-identical) and its own transformer component second (`ZImageFolders.snapshot`
  / `.transformer`); Beyond Reality's root files install under `transformer/` (`installName`) and its unused
  `norm_final.weight` is dropped on load (the one marked change in `Vendor/ZImage`). The better models are
  `fullSizeOnly`; the model meant for the least memory steps down. Other engines' selections have no fallbacks.
- LaMa for Remove (`docs/superpowers/specs/2026-12-22-lama-remove.md`): engine `coreml-inpainter`, variant `lama`
  (fp32, tasks `[remove]`, one sizeless `erase` peak, 1.32 GB measured × 1.25), `InpaintEngine` /
  `CoreMLInpaintEngine` (`.all`, `.cpuOnly` once on a failed fill; the crop stretched to the model's 800² and back,
  the mask binary). `JobRunner+Erase`: after naming and the limits, a Remove the job named itself whose name isn't
  `ObjectNamer.personName` runs on LaMa when one is present (`.inpaint` over the grown blend mask, the usual finish);
  else FLUX. Remove is available with LaMa alone (`FeatureAvailability`); a person then needs FLUX (`modelMissing`).
  A LaMa fill is guarded like a click (frees FLUX only when it must); a failing LaMa gives way to FLUX when FLUX can
  do the Remove (not on cancel or memory). The guard frees the inpainter with the upscaler and segmenter. GPU check: `LaMaGPUTests` (`IMAGEN_LAMA_PACKAGE`).
- Engines in the catalog: each variant names its `engine` (`flux2`, `zimage`, `coreml-upscaler`, `coreml-segmenter`,
  `coreml-inpainter`); `ModelSelector` picks FLUX
  variants for every task but `upscale`/`select`, the upscaler only for `upscale` and the segmenter only for `select`
  (the catalog refuses a non-FLUX variant with another task or a FLUX variant that lists either). Upscale (`.upscale` task and work kind): `JobRunner+Upscale`
  drops any text first, never calls FLUX, checks the 64 MP cap and the content limits (nothing to refuse without text),
  then the memory guard on the upscaler's one sizeless peak (`side: 0`). `JobRunner.guarded` frees FLUX's kept model
  when `worthReleasing` says so (it can't serve an upscale) and the upscaler's whenever the plan doesn't fit as it is.
- Archives: a catalog file may list `unpack` inner files (the upscaler's `.mlpackage.zip`). After the zip's own SHA-256,
  `Unpacker` checks the directory and local records (`ZipDirectory`: plain zip only, records tile the archive, the
  directory ends at the end record, names compared as bytes, no links or unsafe modes from any host, exactly the
  catalog's inner files), extracts them itself (`ZipExtractor`: zlib raw inflate to exact size and CRC-32, the stream
  ending at the last byte, files `O_CREAT|O_EXCL|O_NOFOLLOW` 0644, folders 0755; never `ditto` or another process),
  walks the tree with `lstat`, hashes every inner file and swaps the top folder in (`RENAME_SWAP`, else parked as
  `.imagen-old-<UUID>`). The marker stamps the inner files too. The compiled `.mlmodelc` beside it is trusted only while
  its `.imagen-compiled` sidecar matches the source stamps, the OS build and every compiled file's stamp.
- Content limits (owner rule, always on, `Safety/ContentLimits.swift`, ages in `ContentLimits+Age.swift` with word tables in `+AgeWords` the prompt's word tokens in `+Tokens` and Improve's streaming hold-back in `+Streaming`, tested
  word lists in English and basic Swedish, German, French, Spanish):
  an Uncensored style counts as sexual context by itself (any minor term, age under 18 or hidden character is refused
  without a sexual word); sexual or nude prompts are refused when a reference, or the image opened for an edit (unless proven imagen's), shows a face
  (`Imaging/FaceDetector`, Apple Vision, on-device; only run when the text would be refused with a face); minors with
  sexual or nude words are always refused (minors terms, or an age 0–17 in digits or spelled out, `mentionsMinorAge`;
  English bare "girl"/"boy" stay off on purpose; fails closed: only valid number compounds make an adult age, and a
  bare year word after a number counts unless it is an "ago" form with no age word such as "old" and no punctuation;
  Improve holds back an unfinished last word and a trailing number and year word while streaming,
  `withoutUnfinishedWord`, `withoutTrailingAgeWords`). `JobRunner` checks them before anything loads, and Improve checks the
  user's text and its answer (a refusal after streaming discards the streamed text).
- If an MLX package can't do an M1 feature, that feature moves to M2. Don't port model pipelines.
- Milestones: M1 = Generate Image with styles, Replace, Remove, Edit by instruction, automatic model setup,
  history, settings, About, signed/notarized DMG. M2 (done) = extend canvas, upscale, click-to-select. Qwen-Image / Qwen-Image-Edit were dropped from M2 on
  2026-12-22; the one Swift MLX port (mzbac/qwen.image.swift) is GPL-3.0, which the MIT app couldn't take in then; imagen is GPL-3.0-or-later since 2026-12-22, so it can
  be revisited. Uncensored mode (owner's decision, 2026-12-22): Z-Image Turbo as
  an optional second engine, its core vendored for macOS 15 (`docs/superpowers/specs/2026-12-22-z-image-spike.md`);
  no check of the finished image (owner's decision), the prompt limits stay.
- Releases: signed with the owner's Developer ID and notarized by a local `scripts/release.sh`
  (`notarytool` Keychain profile). Signing credentials never go in the repo or CI.

## Design

Låda Glass 2.6.0 (`~/Desktop/code/tools/design`, preview: `design/preview.html` there): dark frosted
glass is the main theme, light the alternative, compact density. Use its `lg-` components and
tokens instead of new styles; don't edit the vendored copy (update it when `claude-check` says it's
old). UI must stay responsive (no sideways scrolling at 375 px) and keyboard accessible. The minimum window is
900 × 600 (sidebar, canvas and prompt bar need it; this is a native Mac app, not a web page).

## Working agreements

- This repo follows the app standards in `~/Desktop/code/tools/standards/STANDARDS.md` (rule IDs,
  severities). `claude-check --repo .` checks it; decisions and reasoned waivers go in `.claude-standards`.
- Plan before building: agree on goals, scope and tech choices first, then implement in small,
  tested steps (failing test first).
- Never commit secrets. `.env` files are gitignored; commit only `.env.example` with placeholders.
- Untrusted data (network, files, URLs, storage, user input) is rendered with `textContent` or a
  sanitizer, never `innerHTML`; no `eval`; no third-party requests (self-host libraries in `vendor/`).
- Keep CI (`.github/workflows/ci.yml`) green; record user-visible changes under "Unreleased" in
  `CHANGELOG.md`.
- Version 0.1.0 (in `VERSION`, the source of truth). The app shows it in About and prints it for `--version`,
  read from the bundled copy `Sources/ImagenCore/Resources/VERSION`: change both together (a test fails if they
  differ). Bump it on every push that changes the app (patch: fixes, minor: features, major:
  breaking changes), and in the same commit move "Unreleased" under the new version and update the
  README's version and "What's new".
- The README stays detailed: what it is, installation, configuration and settings, how-tos, and
  screenshots in a grid with a caption under each.
- There is no GitHub remote yet. Don't push or create repos unless asked.
