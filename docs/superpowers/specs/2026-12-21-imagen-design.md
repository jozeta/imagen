# imagen: design

Date: 2026-12-21 · Status: draft for approval (builder check done)

## Intent

A simple, local image generator and editor for Apple Silicon Macs. You pick what kind of image you
want (photo, cartoon, manga, art, text), type a prompt, and get an image. You can also open an image
and change it, by brushing over a part and describing what goes there or by typing an instruction.

The point is that **the app does the configuration for you**. It picks the right model for the
profile and the task, sizes it to the Mac's memory, and downloads it. There are no samplers, CFG
scales or checkpoint files to understand. Everything runs on the Mac, with no account or cloud.

**Why:** existing Mac apps are either powerful but complicated (Draw Things), or simple but stalled
on 2024-era models (DiffusionBee, no release since August 2024). Fooocus gets the "preset downloads
the right model" idea right, but it is a Python/browser app, not a Mac app. imagen aims for that
simplicity, natively on the Mac and with current models.

## Who it's for

Mac users with Apple Silicon who want local AI images without learning the tooling. The project is
public and open source on GitHub. Output is meant for **non-commercial use**.

## Goals

- Text to image, with a **profile** picker: Photo, Cartoon, Manga/Anime, Art, Text.
- Editing an opened image (M1): **Replace** (brush a mask, type what goes there), **Remove** (brush a
  mask, the area is filled with background), **Edit by instruction** (no mask, "make it night").
- Automatic setup: detect the Mac's RAM, pick a model and quantization per profile and task, download
  it with progress, and verify it.
- Simple UI in Låda Glass (dark default, light alternative), keyboard accessible, with a version
  number in the app.

## Non-goals (M1)

- Extend canvas (outpaint; built, see `2026-12-21-extend-canvas-design.md`), upscaling (built, see `2026-12-21-upscale-design.md`), click-to-select objects (built, see `2026-12-22-click-to-select-design.md`): **M2**.
- A dedicated anime model on a second engine (SDXL/Illustrious via Core ML): later milestone.
- LoRAs, ControlNet, training, video, batch queues, node graphs, power-user sampler settings.
- Intel Macs, 8 GB Macs, iOS/iPad, App Store distribution.

## Anti-goals (a failure even if it works)

- The user has to pick model files, quantizations or samplers to get a good result.
- The app crashes or swaps the Mac to a crawl because a model doesn't fit in memory.
- Anything leaves the Mac other than downloading models from the pinned sources.
- Python, a bundled server or a second app the user must install.

## Constraints

- macOS 15+ (required by the MLX package; owner decision 2026-12-21), Apple Silicon only. SwiftPM project (existing scaffold), SwiftUI, Låda Glass 2.6.0.
- Distributed from GitHub (not the App Store), so no sandbox limits on large model files.
- Code licence MIT. Each model keeps its own licence. The app shows it before download, and the README
  says output is for non-commercial use. Non-commercial-licensed models are allowed.
- App standards apply (`~/Desktop/code/tools/standards/STANDARDS.md`): TDD, CI green, CHANGELOG,
  threat model in SECURITY.md, 24-hour time, responsive window down to a small size.
- Network: the only outbound requests are model downloads from Hugging Face. This needs a reasoned
  SEC-3P-1 waiver in `.claude-standards`.
- **Only models that download without an account** (decided 2026-12-21). No Hugging Face login or
  token in M1. Gated models such as FLUX.2 dev and FLUX.2 Klein 9B are out unless their gating changes.
  An optional token for gated models could come later.
- mlx-swift compiles its Metal shaders only through Xcode's build system, so building and testing
  move from `swift build`/`swift test` to `xcodebuild` (verify while planning). CI and docs follow.
- Distribution: signed with the owner's Apple Developer ID and notarized. A local release script
  (`scripts/release.sh`, using a `notarytool` Keychain profile) builds a signed, notarized DMG for
  GitHub Releases. Signing credentials never go into the repo or CI (my call).

## Approaches considered

| | Approach | Trade-off |
|---|---|---|
| **A (chosen)** | **Native Swift + MLX**: link an MLX Swift diffusion package and run models on the GPU in-process | One `.app`, no Python, fast, testable in Swift. The packages are young single-maintainer projects, and SDXL-family anime models are not covered. |
| B | Swift app + bundled Python helper (`mflux`/`diffusers`) | Widest model support on day one, but a 1–3 GB install, packaging pain, two languages and a local server in the attack surface. |
| C | Front end to Draw Things' server or ComfyUI | Least engine code, but the user must install and run another app, which defeats "does the heavy lifting". |

**Picked A** (user decision, 2026-12-21). The engine sits behind our own protocol so that a package
can be replaced without touching the UI.

## Design

### Architecture

```
Sources/Imagen/          SwiftUI views (Låda Glass), view models; no model logic
Sources/ImagenCore/      pure logic, unit-tested without a GPU:
  HardwareProfile        RAM, chip → memory tier
  ModelCatalog           bundled JSON: models, variants, sizes, licences, pinned revisions, SHA-256
  ModelSelector          (profile, task, tier) → model variant + default steps/size  ← the core rule
  ProfilePreset          per-profile prompt styling and defaults
  DownloadManager        resumable download, hash check, disk-space check
  ImageEngine (protocol) generate / inpaint(mask) / edit(instruction), with progress + cancel
  Mask                   brush strokes → mask bitmap
Sources/ImagenEngineMLX/ ImageEngine conformance wrapping the chosen MLX Swift package
```

The UI never names a model. It asks for a task with a profile, `ModelSelector` resolves what to run,
and `ImageEngine` runs it.

### Memory tiers (updated after the engine spike, `2026-12-21-engine-spike.md`)

| Tier | RAM | Model | Largest work size |
|---|---|---|---|
| Unsupported | < 16 GB | clear message, no attempt | |
| Small | 16 GB | FLUX.2 Klein 4B, 4-bit | 768×768 (about 0.6 MP) |
| Medium | 24–32 GB | FLUX.2 Klein 4B, 8-bit | 1024×1024 (1 MP) |
| Large | 48–63 GB | FLUX.2 Klein 4B, bf16 | Create 1536×1536; Text and edits 1024×1024 |
| Extra large | 64 GB+ | FLUX.2 Klein 4B, bf16 | Create 2048×2048 (4 MP); edits 1536×1536; Text 1024×1024 |

The Extra large tier was added at the owner's request (2026-12-21). Measured on the 64 GB Mac: Create 2048² 36 GiB
in about 86 s, Replace 1536² 31 GiB in about 40 s, instruction edit 1536² 27 GiB in about 93 s. Text stays at
1024² on every tier because larger sizes garble lettering.

Measured peaks (64 GB Mac, 4-bit): Create 12.4 GiB at 1024², 7.9 GiB at 768², 4.8 GiB at 512²;
Replace 15.9 GiB at 1024², 11.4 GiB at 768². 16 GB Macs are **supported but untested on real
hardware** (owner decision 2026-12-21). The 8-bit transformer comes from a single-maintainer repo
(`aydin99/FLUX.2-klein-4B-int8`), accepted by the owner: pinned and hash-checked, so the worst case
is new 8-bit downloads failing.

**Memory guard** (my call): before loading, check free memory against the catalog's measured peak
for that variant, task kind and work size. If it won't fit, use a smaller work size first
(… → 1024 → 768 → 512), then a smaller variant, or stop with a clear message. A model still loaded from the
previous job is released and free memory read again before anything is stepped down. Never swap the Mac to a crawl. A hidden
"force tier" setting lets the Small and Medium choices be tested on the owner's 64 GB M5 Pro.
Real low-memory behaviour stays unverified until someone runs it on a 16 GB Mac.

### Profile → model (first proposal; verify licences and Swift support while planning)

| Profile / task | Model family |
|---|---|
| Photo, Art | FLUX.2 Klein 4B |
| Cartoon, Manga/Anime | FLUX.2 Klein 4B + a tuned style preset (dedicated anime model later) |
| Text in image | FLUX.2 Klein 4B in M1; Qwen-Image in M2 |
| Replace / Remove | FLUX.2 Klein 4B masked inpainting (`compositeOnOriginal: true`) |
| Edit by instruction | FLUX.2 Klein 4B edit in M1; Qwen-Image-Edit in M2 |

Engine: `flux-2-swift-mlx` 3.2.0 (MIT), pinned exactly. Its own downloader is not used: the app
downloads the pinned, hash-checked files and places them where the package looks.

A model is downloaded the first time a profile or task needs it, after a sheet that shows its size
and licence. The catalog ships with the app (pinned revisions and hashes) and is not fetched live.

### Screen (one window)

```
┌ Sidebar ─────────┬ Canvas ──────────────────────────────┐
│ ◉ Create  ○ Edit │                                      │
│ Profile:         │        [image / drop zone]           │
│  Photo  Cartoon  │   Edit mode: brush, eraser, size,    │
│  Manga  Art Text │   undo; Replace | Remove | Instruct  │
│ Size: □ ▭ ▯      ├──────────────────────────────────────┤
│ History ▸        │ [ prompt …                ] [Create] │
└──────────────────┴──────────────────────────────────────┘
```

**Full-resolution edits** (my call): Replace and Remove regenerate only the masked region (cropped
with a margin, scaled to model size), then scale it back and blend it into the original with a
feathered edge. A 24 MP photo stays 24 MP. Edit by instruction works on the whole image at model
resolution and says so. The crop/scale/feather maths lives in `ImagenCore` and is unit-tested.

Progress shows in place with a Cancel button. Results are kept in a history strip and saved as PNG.
Settings: output folder, model storage folder, appearance, models on disk (with sizes and delete),
and an "About" page showing the version from `VERSION`.

### Security and privacy

Untrusted input: opened images (decoded via ImageIO, size-capped), downloaded model files (pinned
revision + SHA-256 before load), and prompts (never executed). No telemetry. The threat model goes in
SECURITY.md.

## Milestones

- **M1:** text to image with the 5 profiles, automatic model selection and download, Replace,
  Remove, Edit by instruction, history, settings, About; signed and notarized DMG.
  **If the MLX Swift package spike shows that no package covers one of these** (masked inpainting,
  instruction edit, Qwen-Image), that feature moves to M2. We don't port pipelines ourselves.
- **M2:** extend canvas (done: `2026-12-21-extend-canvas-design.md`), upscale (done: `2026-12-21-upscale-design.md`), click-to-select an object as a mask (done: `2026-12-22-click-to-select-design.md`), Qwen-Image / Qwen-Image-Edit (moved from M1 by the engine spike: no MLX Swift package runs them; M1 uses FLUX.2 Klein 4B for Text and instruction edits) were dropped from M2 on 2026-12-22 for the same reason; they return only if such a package appears. M2 is done.
- **Later:** dedicated anime model via a second engine (Core ML SDXL), more profiles.

## Decisions from the builder check (2026-12-21)

- No gated models or tokens in M1 (owner's decision).
- A feature the MLX packages can't do moves to M2 (owner's decision).
- Signed + notarized releases with the owner's Developer ID, built locally (owner has a Developer
  ID; local script is my call).
- Full-resolution compositing for masked edits, memory guard, force-tier setting (my calls).

## Left to the builder

- Which MLX Swift package to adopt (`flux-2-swift-mlx`, `mlx-swift-image`, `vmlx-flux`): compare
  model coverage, inpainting support, licence and maintenance in a short spike, then pin it.
- Exact tier thresholds, step counts and per-profile prompt styling, tuned by testing.
- Image sizes offered, history storage format, PNG metadata.
