# Engine spike: MLX Swift package and pinned models

Date: 2026-12-21 · Machine: Apple M5 Pro, 64 GiB, macOS 27.2, Xcode 27.3, Swift 6.4.4

## Decision

**`flux-2-swift-mlx` 3.2.0** (`https://github.com/VincentGourbin/flux-2-swift-mlx.git`, `exact: "3.2.0"`,
commit `c67e1e811187f50469aa8763d1406c51585b63c5`). It pins `mlx-swift` `exact: "0.33.0"`, so the app must
resolve to that same mlx-swift.

Products to link: `Flux2Core` (pipeline: text to image, reference-image edit), `Flux2Chains`
(`Flux2MaskedInpaintingChain` for Replace/Remove). `FluxTextEncoders` is pulled in by `Flux2Core`.

Why: it is the only candidate that runs at all for every M1 edit mode. It does FLUX.2 Klein 4B text to
image, **mask-constrained** inpainting (verified: 0 pixels outside the mask change), and instruction
edits through Klein's reference-image conditioning. MIT licence, released 2026-11-21, active.
It does **not** support Qwen-Image or Qwen-Image-Edit (see "Moves to M2").

## Candidates

| | flux-2-swift-mlx | mlx-swift-image | vmlx-flux |
|---|---|---|---|
| Licence | MIT | MIT | **none** (README: "TBD") |
| Last release | v3.2.0, 2026-11-21 (GitHub release) | tag 0.3.0 (no GitHub releases); last push 2026-12-13 | no release or tag; last commit 2026-04-13 |
| Swift tools / platform | 6.0 / **macOS 15+** | 6.0 / **macOS 26.2+** | 5.10 / macOS 14+ |
| FLUX.2 Klein 4B text to image | yes (verified) | yes (q4 only) | scaffold only: throws `notImplemented` |
| Mask-constrained inpainting | yes: `Flux2MaskedInpaintingChain` with `compositeOnOriginal: true` (or `maskCropPadding`) pastes the result onto the untouched original; without it, the whole canvas is VAE-round-tripped (verified, see below) | no | scaffold only |
| Instruction edit | Klein reference-image edit (`generateImageToImage(images:)`), verified | no (image to image from a starting image only, SDEdit-style) | scaffold only |
| Qwen-Image text to image | **no** | no | scaffold only |
| Qwen-Image-Edit | **no** | no | scaffold only |
| Pre-quantized weights | 8-bit transformer from a pre-quantized quanto checkpoint; MLX 4/8-bit Qwen3 text encoders; int4/mxfp4/nvfp4/mxfp8 transformer quantized on the fly from bf16 | q4 MFLUX snapshots only | n/a |
| Progress callback | yes, `(step, total)` | yes, throwing `onStep` | `AsyncThrowingStream` events (but nothing runs) |
| Cancellation | **no API**: no `Task` cancellation check and the callbacks can't throw. Works in practice by calling `await pipeline.clearAll()` from another task: the loop throws `generationCancelled` at the next step (measured 2.5 s ≈ one step) and the models are unloaded | yes (throw from `onStep`) | `.cancelled` event (nothing runs) |
| Other | Downloads from HF `main` unpinned, no hash check (the app stages files itself, see below) | Does not download weights | Depends on `.package(path: "../vmlx-swift-lm")`, so it can't even resolve as a remote package |

vmlx-flux is a scaffold with no licence; mlx-swift-image covers only text to image and needs macOS 26.2.

## Build

Both work with Xcode 27.3 / Swift 6.4.4; **`swift build` is enough**:

- `swift build -c release` (and `swift build`, debug): Build complete (83 s cold, release). Swift 6.4's
  SwiftPM build system compiles the Metal shaders: `.build/out/Products/<Config>/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib`.
  The binary runs on the GPU (no "Failed to load the default metallib").
- `xcodebuild -scheme Spike -destination 'platform=macOS' build`: BUILD SUCCEEDED (60 s), without
  `-skipPackagePluginValidation`; the Debug binary also ran a 1024² generation.
- Note: products now live under `.build/out/Products/<Config>/`, not `.build/<config>/`. The metallib is in
  the `mlx-swift_Cmlx.bundle` next to the executable, so a packaged `.app` must ship that bundle.
- The package needs **macOS 15** (`platforms: [.macOS(.v15)]`); the owner accepted macOS 15 (see "Owner decisions").

## Gating (no token, `curl -sI https://huggingface.co/<repo>/resolve/main/<file>`)

| Repo | File | Status |
|---|---|---|
| black-forest-labs/FLUX.2-klein-4B | flux-2-klein-4b.safetensors, vae/diffusion_pytorch_model.safetensors | 302 (open) |
| aydin99/FLUX.2-klein-4B-int8 | diffusion_pytorch_model.safetensors | 302 (open) |
| lmstudio-community/Qwen3-4B-MLX-4bit | model.safetensors | 302 (open) |
| lmstudio-community/Qwen3-4B-MLX-8bit | model.safetensors | 302 (open) |
| Qwen/Qwen-Image, Qwen/Qwen-Image-Edit | vae/diffusion_pytorch_model.safetensors | 302 (open, but no package runs them) |
| black-forest-labs/FLUX.2-klein-9B (control) | model_index.json | 401 (gated, out) |

## Measurements (1024×1024, 4 steps, guidance 1.0, seed 42, warm file cache)

`/usr/bin/time -l` "peak memory footprint". "Default" = the package's memory settings on this 64 GB Mac.
"Low" = `memoryOptimization: .recommended(forRAMGB: 16 or 24)` + `memoryProfile = .conservative`, the
settings the package would pick on a 16/24 GB Mac (a simulation: real 16 GB behaviour is untested).

| Variant | Task | Wall time | Peak (default) | Peak (low) |
|---|---|---|---|---|
| q4 (int4 on the fly + Qwen3 4-bit) | text to image | 13.7 s | 13,279,168,192 | 12,041,947,008 |
| q4 | Replace (inpaint) | 13.5 s | 17,097,130,920 | 17,098,015,728 |
| q4 | Instruction edit | 26.4 s | 14,945,191,688 | 12,336,809,736 |
| q8 (int8 checkpoint + Qwen3 8-bit) | text to image | 14.7 s | 15,226,357,896 | 13,986,678,920 (24 GB) |
| q8 | Replace | 14.0 s | 17,097,524,184 | 17,097,196,432 (24 GB) |
| q8 | Instruction edit | 28.3 s | 17,038,624,616 | 14,453,213,272 (24 GB) |
| bf16 (+ Qwen3 8-bit) | text to image | 14.7 s | 18,862,873,248 | — |
| bf16 | Replace | 15.3 s | 18,859,416,080 | — |
| bf16 | Instruction edit | 27.5 s | 20,519,426,888 | — |

Resolution matters more than quantization (q4, low settings, text to image): 512² 5,117,740,928 B / 4.6 s;
768² 8,461,829,896 B / 8.1 s; 1024² 12,041,947,008 B / 14.1 s. Replace at 768² (q4, low): 12,200,002,472 B.
q4 loads the 7.75 GB bf16 transformer and quantizes it at load, so the q4 download equals the bf16 size.
First run with downloads (q4): 235.7 s, of which 162 s download.

**Mask-constrained check** (`Spike diff` over the 958,576 pixels outside a 300×300 mask on a 1024² photo):

- `compositeOnOriginal: true`: **0 changed** (q4, q4 low, q8, bf16). Inside the mask 89,969 of 90,000 changed
  (a red ball appeared on the bench).
- `compositeOnOriginal: false`: 946,440 changed, max channel delta 129: the raw chain output is a VAE
  round-trip of the whole image. The app must always set `compositeOnOriginal: true` (or `maskCropPadding`)
  and feather the mask, since a hard mask leaves a visible seam.

**Instruction edit**: "make it night" only darkened the photo to dusk at 4 steps (all variants). A descriptive
prompt ("Turn this photo into a night scene: dark night sky, the park lit only by a street lamp and moonlight,
same bench and trees") gave a convincing night scene with a lit street lamp. The edit preset should expand short
instructions into a full scene description.

## Catalog variants

All three: licence **Apache-2.0**, licenceURL
`https://huggingface.co/black-forest-labs/FLUX.2-klein-4B/blob/e7b7dc27f91deacad38e78976d1f2b499d76a294/LICENSE.md`
(the components' own licences: aydin99 int8 repo `license: apache-2.0` in its model card, derived from Klein 4B;
Qwen3-4B MLX repos `license: apache-2.0`, link `https://huggingface.co/Qwen/Qwen3-4B/blob/1cfa9a7208912126459214e8b04321603b3df60c/LICENSE`).
defaultSteps **4**, guidance 1.0 (Klein 4B is step-distilled). `peakMemoryBytes` = the highest measured value
over the three tasks at 1024² with default settings, taken from the measurement table above (all measured, none
estimated): q4 = Replace 17,097,130,920; q8 = Replace 17,097,524,184; bf16 = edit 20,519,426,888.

The app's catalog keeps a peak per kind and side instead of this one number (see "Peaks for every reachable
work size").

Each variant spans several repos, so a catalog variant needs a list of **components** (repo + revision +
files), not a single repo. Hashes: LFS files from the HF tree API `lfs.oid`; small non-LFS files downloaded at the
pinned revision and hashed with `shasum -a 256`. Every hash below matched the files the package downloaded.

| id | components | peakMemoryBytes | defaultSteps |
|---|---|---|---|
| `flux2-klein-4b-q4` | transformer-bf16 (quantized to int4 at load), vae, text-encoder-4bit | 17097130920 | 4 |
| `flux2-klein-4b-q8` | transformer-int8, vae, text-encoder-8bit | 17097524184 | 4 |
| `flux2-klein-4b-bf16` | transformer-bf16, vae, text-encoder-8bit | 20519426888 | 4 |

Download totals (sum of the files below): q4 10,196,526,161 B; q8 8,334,214,451 B; bf16 12,207,662,733 B.
q4 and bf16 share the bf16 transformer, q8 and bf16 share the 8-bit text encoder, all three share the VAE
(all components together: 18,362,618,913 B).

### Components

**transformer-bf16**: repo `black-forest-labs/FLUX.2-klein-4B`, revision `e7b7dc27f91deacad38e78976d1f2b499d76a294`

| path | size | sha256 |
|---|---|---|
| model_index.json | 446 | 51a76cb1cf3ed37423a1128c79c22faee8e6fbe7f5aaeb737f0a258930dbaac0 |
| flux-2-klein-4b.safetensors | 7751105712 | ec3d4e733a771f61c052fb4856c48b336c55eaf2c65487c2a1faeb9bbda7a343 |

The VAE comes from the BFL repo for every variant, including q8: the package loads the int8 repo's root files
only, and the q8 runs (text to image, Replace, edit) worked with the BFL VAE. The int8 repo has its own
`vae/config.json` (933 bytes vs 821 in the BFL repo); it is not downloaded or used.

**vae**: repo `black-forest-labs/FLUX.2-klein-4B`, revision `e7b7dc27f91deacad38e78976d1f2b499d76a294`

| path | size | sha256 |
|---|---|---|
| vae/config.json | 821 | 0d6dfb69ae95a5e2ac9836284bbb63d8b38ce67b25ba2dff380752b2a10ab948 |
| vae/diffusion_pytorch_model.safetensors | 168120878 | ca70d2202afe6415bdbcb8793ba8cd99fd159cfe6192381504d6c4d3036e0f04 |

**transformer-int8**: repo `aydin99/FLUX.2-klein-4B-int8`, revision `f38839c94b597211dea83b1326f1bb4ce4142524`

| path | size | sha256 |
|---|---|---|
| config.json | 523 | 8e41d76ed6ff0ff2238ee5002579359967ddda011e5a5b448e700363909c9330 |
| quanto_qmap.json | 12269 | df61c076f376e322e7ba54805473e9d6d1aaa3f714d146f589cf2859953e3db8 |
| diffusion_pytorch_model.safetensors | 3877645084 | fb6e95fd62f2af89151cef9f22a99da842a0968ecec35bdeaf8d58403ad14f8d |

`merges.txt` is intentionally left out of both Qwen3 lists: the package's downloader fetches only `*.json` and
`*.safetensors` (it never fetched `merges.txt`), and every run tokenized from `tokenizer.json` without it.

**text-encoder-4bit**: repo `lmstudio-community/Qwen3-4B-MLX-4bit`, revision `480ec45ecf06ae3c061e4ef11345d05c7fdb02f1`

| path | size | sha256 |
|---|---|---|
| added_tokens.json | 707 | c0284b582e14987fbd3d5a2cb2bd139084371ed9acbae488829a1c900833c680 |
| config.json | 937 | b5efdcf3b0035a3638e7228dad4d85f5c4a23f156eb7cdb0b44c8366a5d34d9b |
| model.safetensors.index.json | 63924 | f7825defe5865d179c3b593173d37056be5f202dcb7153985cf74e75ecf1628b |
| special_tokens_map.json | 613 | 76862e765266b85aa9459767e33cbaf13970f327a0e88d1c65846c2ddd3a1ecd |
| tokenizer_config.json | 10219 | 8e7dd4250db58b2a29792562d727b2715dc0fe79a94b446caa4c07db39eceba6 |
| tokenizer.json | 11422654 | aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4 |
| vocab.json | 2776833 | ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910 |
| model.safetensors | 2263022417 | 365a6fff57490ca4e89e354c3295b7f2f60ac3fcb0a8a3fa06e21b80bb4d19ca |

**text-encoder-8bit**: repo `lmstudio-community/Qwen3-4B-MLX-8bit`, revision `65ade2e73183ae9123edd7e5debabe260b21422a`

| path | size | sha256 |
|---|---|---|
| added_tokens.json | 707 | c0284b582e14987fbd3d5a2cb2bd139084371ed9acbae488829a1c900833c680 |
| config.json | 937 | 15b6d29e97126abf723e3a2fad21060057ceaa677c93aaa69baf29555ac92521 |
| model.safetensors.index.json | 63924 | f5258499bb714784358d656872d7e37c744545de99c106d0c3e75ef1aa9cab37 |
| special_tokens_map.json | 613 | 76862e765266b85aa9459767e33cbaf13970f327a0e88d1c65846c2ddd3a1ecd |
| tokenizer_config.json | 10219 | 8e7dd4250db58b2a29792562d727b2715dc0fe79a94b446caa4c07db39eceba6 |
| tokenizer.json | 11422654 | aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4 |
| vocab.json | 2776833 | ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910 |
| model.safetensors | 4274158989 | 5903c1bcd2bf5853a5d0ba7c6bb09534cc4631f5845fd5918d59d6b64e0efe50 |

Dropped: `qwen-image-q4`, `qwen-image-q8`, `qwen-image-edit-q4`, `qwen-image-edit-q8` (no package runs them).

### How the app feeds the package

The package's own downloader fetches from `main` without a revision or hash check, so the app's
`DownloadManager` downloads the pinned files above, verifies SHA-256, and places them where the package looks,
so the package never downloads anything:

- `ModelRegistry.customModelsDirectory = <models>` and `TextEncoderModelDownloader.customModelsDirectory = <models>`
  (then `TextEncoderModelDownloader.reconfigureHubApi()`).
- Transformer bf16 → `<models>/black-forest-labs/FLUX.2-klein-4B-klein4b-bf16/` (root files of the repo).
- Transformer int8 → `<models>/black-forest-labs/FLUX.2-klein-4B-klein4b-8bit/` (the aydin99 files, under the BFL name).
- VAE → `<models>/black-forest-labs/FLUX.2-klein-4B-vae/` (`config.json`, `diffusion_pytorch_model.safetensors`, without `vae/`).
- Text encoder → any folder, passed as `Flux2Pipeline(..., kleinEncoderPath:)`. Use this: without it the package
  picks whichever Qwen3 variant is already on disk, preferring 8-bit, whatever quantization was asked for.
- Pipeline: `Flux2Pipeline(model: .klein4B, quantization: .init(textEncoder: .mlx4bit, transformer: .int4) /
  (.mlx8bit, .qint8) / (.mlx8bit, .bf16), vaeVariant: .standard, kleinEncoderPath:)`. The package default VAE is
  `.smallDecoder` (another repo); the spike used `.standard` to keep to one BFL repo.

## Larger work sizes (64 GB)

Measured 2026-12-21 on the same M5 Pro 64 GB, same harness, bf16 and q8 (Qwen3 8-bit encoder via
`kleinEncoderPath`), square sides, 4 steps, guidance 1.0, seed 42. Create used "a lighthouse on a rocky coast
at dusk, detailed, photograph"; Text used "a shop sign that says FRESH BREAD"; Replace and Edit ran on that
variant's own Create output at the same side. Replace: the 300×300 mask scaled with the side (450² at 1536,
600² at 2048, centred), `compositeOnOriginal: true`, `maxPixels: side²`. Edit: a descriptive night prompt,
`maxReferencePixels: side²`. Every run had a guard (kill above 52 GiB footprint or 300 s); **no run hit it, no
errors**, so 1792² was not needed. Peak = `/usr/bin/time -l` peak memory footprint. Images:
`~/Pictures/imagen-spike-large/<variant>-<task>-<side>.png` (24 files, outside the repo).

| variant | task | side | seconds | peak bytes | peak GiB | notes |
|---|---|---|---|---|---|---|
| bf16 | create | 1024 | 15.3 | 18861136424 | 17.57 | clean |
| bf16 | create | 1536 | 34.7 | 30034614920 | 27.97 | clean, coherent |
| bf16 | create | 2048 | 85.9 | 39002724856 | 36.32 | coherent, sharp; composition zooms out (tiny lighthouse) and a second red tower appears beside it |
| bf16 | text | 1024 | 15.2 | 19390470864 | 18.06 | "FRESH BREAD" correct |
| bf16 | text | 1536 | 34.4 | 30034598464 | 27.97 | correct words plus a repeated garbled third line ("REA") |
| bf16 | text | 2048 | 81.2 | 39577737840 | 36.86 | repeated/garbled line ("FRESH / FRLEN / BREAD") |
| bf16 | replace | 1024 | 16.7 | 18867722792 | 17.57 | 0 of 958,576 outside pixels changed |
| bf16 | replace | 1536 | 39.0 | 33650820032 | 31.34 | 0 of 2,156,796 outside pixels changed |
| bf16 | replace | 2048 | 97.4 | 50814469104 | 47.32 | 0 of 3,834,304 outside pixels changed |
| bf16 | edit | 1024 | 33.8 | 21478496880 | 20.00 | night scene |
| bf16 | edit | 1536 | 93.0 | 29298121328 | 27.29 | night scene |
| bf16 | edit | 2048 | 224.5 | 47247022800 | 44.00 | good night scene (stars, lit lighthouse) |
| q8 | create | 1024 | 18.0 | 15010777080 | 13.98 | clean |
| q8 | create | 1536 | 34.5 | 26399410288 | 24.59 | clean |
| q8 | create | 2048 | 75.5 | 42445522768 | 39.53 | coherent; same zoom-out as bf16 |
| q8 | text | 1024 | 16.7 | 15225980824 | 14.18 | correct |
| q8 | text | 1536 | 38.5 | 25883723840 | 24.11 | extra garbled line ("REA") |
| q8 | text | 2048 | 74.8 | 41780807600 | 38.91 | repeated/garbled line ("FRLEAT") |
| q8 | replace | 1024 | 17.8 | 17097360272 | 15.92 | 0 outside pixels changed |
| q8 | replace | 1536 | 48.1 | 33655636952 | 31.34 | 0 outside pixels changed |
| q8 | replace | 2048 | 90.0 | 50883085368 | 47.39 | 0 outside pixels changed |
| q8 | edit | 1024 | 29.0 | 16983050328 | 15.82 | night scene |
| q8 | edit | 1536 | 91.5 | 27006781648 | 25.15 | night scene |
| q8 | edit | 2048 | 212.1 | 43719821208 | 40.72 | night scene |

Replace content: the centred mask falls on sky/sea, and the "red ball on the rocks" never appeared at any size
(1024 included). The model filled the region with matching scenery, so this run checks memory, time and the
mask constraint, not Replace quality at large sizes.

Note: bf16 edit at 1024² peaked at 21,478,496,880 B here, about 1 GB above the catalog's 20,519,426,888 (other
photo and prompt). Peaks vary with input by about 1 GB, so the memory guard needs a margin.

**What the docs say about maximum resolution.** The FLUX.2 Klein 4B model card (revision e7b7dc2…) gives no
maximum; its example uses 1024×1024. The package's `docs/CLI.md` has a "Klein at maximum resolution
(2048×2048)" example and a `--megapixels` budget of 0.25–4.0 for image preparation. Image-to-image references
default to `maxReferencePixels = 1024*1024`, and the inpainting chain defaults to `maxPixels = 1024*1024`; both
must be raised to work above 1 MP, as done here.

**Read of the artefacts.** Photos hold up to 2048²: no tiling and no duplicated limbs (no people in the test).
At 2048 the composition changes (wider, smaller subject) and a duplicate structure appeared once. Text is the
clear failure: at 1536² and 2048² both variants repeat or garble the sign's words, while 1024² is correct. So
the Text profile should stay at about 1 MP, and the larger sizes suit Photo/Art.

**Largest side that worked well on 64 GB** (all under the 52 GiB guard):

| task | largest good side | peak GiB (bf16 / q8) | seconds (bf16 / q8) |
|---|---|---|---|
| Create (photo/art) | 2048 | 36.32 / 39.53 | 85.9 / 75.5 |
| Create (text) | 1024 | 18.06 / 14.18 | 15.2 / 16.7 |
| Replace | 2048 (memory and mask only; content not judged) | 47.32 / 47.39 | 97.4 / 90.0 |
| Edit | 2048 | 44.00 / 40.72 | 224.5 / 212.1 |

Replace at 2048 (47.4 GiB) and Edit at 2048 (≈3.5–3.75 min) are near the limits; 1536 is the comfortable
size for both (≈25–31 GiB, 40–95 s). The q8 peaks are not lower than bf16 at 2048: activations, not weights,
dominate at large sizes.

## Peaks for every reachable work size (catalog)

Measured 2026-12-21 for plan Task 3 on the same M5 Pro 64 GB and harness (`scripts/run-peaks.sh`), to fill every
(variant, kind, side) cell the Global Constraints work-size table can reach: each variant's own tier and, because
the memory guard tries fallbacks from the tier's maximum side down, the sides it can reach as a fallback (q4 up to
2048 create and 1536 Replace/Edit; q8 and bf16 at 512 and 768). Default memory settings, one job at a time, square
sides, 4 steps, guidance 1.0. Text encoder passed via `kleinEncoderPath` (Qwen3 4-bit for q4, 8-bit for q8/bf16).
Create: "a lighthouse on a rocky coast at dusk, detailed, photograph", seed 42. Replace: the "Replace recipe" (seed 1,
strength 1.0, `compositeOnOriginal: true`, `maxPixels: side²`) on that variant's own Create output at the same side,
centred square mask of 300/1024 of the side, feathered σ = side/32, prompt "…, a small wooden boat floating on the
sea in the centre of the picture, …". Edit: the descriptive night prompt, `maxReferencePixels: side²`. Seconds are
wall time including model load. Guarded (52 GiB / 300 s): no run hit it, no errors. Images:
`~/Pictures/imagen-spike-peaks/` (outside the repo).

| variant | task | side | seconds | peak bytes | peak GiB | notes |
|---|---|---|---|---|---|---|
| q4 | create | 512 | 4.02 | 6759220976 | 6.30 | |
| q4 | create | 768 | 7.01 | 9600927520 | 8.94 | |
| q4 | create | 1536 | 33.82 | 24472028912 | 22.79 | |
| q4 | create | 2048 | 78.01 | 39423035024 | 36.72 | same zoom-out as bf16/q8 at 2048 |
| q4 | replace | 512 | 4.28 | 8743896048 | 8.14 | |
| q4 | replace | 768 | 7.51 | 12199887808 | 11.36 | boat inside the mask |
| q4 | replace | 1536 | 35.30 | 33651065792 | 31.34 | |
| q4 | edit | 512 | 6.20 | 8384874176 | 7.81 | |
| q4 | edit | 768 | 13.05 | 11289741064 | 10.51 | |
| q4 | edit | 1536 | 86.57 | 25694455560 | 23.93 | |
| q8 | create | 512 | 4.73 | 9883404400 | 9.20 | |
| q8 | create | 768 | 8.33 | 11491657720 | 10.70 | |
| q8 | replace | 512 | 4.92 | 10788456584 | 10.05 | |
| q8 | replace | 768 | 8.98 | 12200936408 | 11.36 | |
| q8 | edit | 512 | 7.40 | 10165487680 | 9.47 | |
| q8 | edit | 768 | 16.57 | 12880693264 | 12.00 | |
| bf16 | create | 512 | 6.41 | 12695165456 | 11.82 | |
| bf16 | create | 768 | 8.09 | 15120980784 | 14.08 | |
| bf16 | replace | 512 | 4.95 | 12501818088 | 11.64 | |
| bf16 | replace | 768 | 8.40 | 15125994144 | 14.09 | |
| bf16 | edit | 512 | 8.46 | 13981702864 | 13.02 | |
| bf16 | edit | 768 | 14.05 | 16862960432 | 15.70 | |

**Catalog peaks** (`Sources/ImagenCore/Resources/catalog.json`): one peak per (variant, kind, side), every value a
measured default-settings peak from this file: these rows, the 1024² table at the top (q4 at 1024), the "Larger work
sizes" table and the Replace recipe run. Where a cell was measured more than once, the catalog takes the highest:
Create includes the Text prompt rows (kind `create`), Replace at 1024 includes the recipe run, Edit at 1024 includes
the larger-sizes run. Low-memory ("Low") peaks are not used. These are 64 GB numbers with the package's default
settings; on a 16 GB Mac the package's own settings may peak lower, so the catalog is on the safe side.

## Owner decisions (2026-12-21)

1. **macOS 15 minimum: accepted.** The app's minimum becomes macOS 15 (`platforms: [.macOS(.v15)]`), as
   flux-2-swift-mlx requires. (The earlier macOS 14+ was in `2026-12-21-imagen-design.md`, Constraints.)
2. **q8 from `aydin99/FLUX.2-klein-4B-int8`: accepted.** Pinned and hash-checked; the worst case is new q8
   downloads failing.
3. **16 GB Macs: kept** (Small tier, 4-bit, work sizes capped at 768²; the memory guard steps down to 512² or
   refuses). Supported but untested on a real 16 GB Mac. The 24 GB headroom for Replace at 1024² is inferred from
   the 15.92 GiB peak, not measured on a 24 GB Mac. Peaks at 512² and 768² (all kinds) were measured for plan
   Task 3, see "Peaks for every reachable work size".

## Moves to M2

- **Qwen-Image text to image** (and Qwen-Image-Edit): no candidate runs Qwen-Image. In M1 the Text profile and
  instruction edits use FLUX.2 Klein 4B on every tier.

Masked Replace/Remove and Edit by instruction stay in M1.

## Replace recipe

Measured 2026-12-21, same Mac and harness, on `bf16-create-1024.png` (the lighthouse) with the same centred
300×300 mask at (362,362). Images: `~/Pictures/imagen-spike-replace/` (named recipe-object-seed).

**Root cause of the missing red ball:** the prompt, not the package. The "Larger work sizes" Replace prompt
put the ball "lying on the rocks in the foreground", but the mask sits on sky, horizon and open sea. The model
drew the scene the prompt describes; RePaint then forced everything outside the mask back to the original, so
only background was left inside it. The control rerun (that prompt, hard mask, seed 42) is bit-identical to
the earlier output. Changing only the prompt so the object is where the mask is ("…floating on the calm sea in
the centre of the picture…") made the ball appear (seeds 1 and 2, hard mask). The chain's parameters were
already right for Replace: `strength` 1.0, no reference image, text-to-image mode. The earlier bench test
worked because its prompt put the ball on the bench, which was inside the mask.

**Recipe** (`Flux2MaskedInpaintingChain`, Klein 4B, 1024²):

- `steps: 4`, `guidance: 1.0`, `strength: 1.0`, `referenceImages: nil`, `useImageAsReference: false`,
  `intent: .replace`, `compositeOnOriginal: true`, `maxPixels: 1024*1024`, no `maskCropPadding`.
- Mask feathered with a Gaussian blur, σ = 32 px at 1024 (≈ width/30, as the package's
  `docs/INPAINTING_GUIDE.md` says).
- Prompt describes the whole image and puts the new object where the mask is: "a lighthouse on a rocky coast
  at dusk, a shiny red ball floating on the sea in the centre of the picture, detailed, photograph" (and the
  same with "a small wooden boat"). The app's prompt builder must say where the object goes (or describe the
  masked region), not just name the object; see the guide's VLM `enrichPromptWithVLM` path for later.

| recipe | object | seeds with the object clearly inside the mask | pixels changed where mask = 0 |
|---|---|---|---|
| hard mask, prompt "on the rocks in the foreground" (control) | ball | 0 of 1 (seed 42) | 0 |
| hard mask, prompt places it in the mask | ball | 2 of 2 | 0 |
| feather σ16 | ball | 4 of 4 | 0 of 889,880 |
| feather σ16 | boat | 4 of 4 | 0 of 889,880 |
| **feather σ32 (recipe)** | ball | **4 of 4** | 0 of 796,864 |
| **feather σ32 (recipe)** | boat | **4 of 4** | 0 of 796,864 |

**Seam:** the hard mask leaves a sharp vertical line where the inside sky meets the outside sky. Feathering
removes the line at σ16 and σ32. What is left: when the model invents scenery at the mask edge (a second cliff
or lighthouse), that scenery fades out over the feather band instead of ending at a line. σ32 is the softer of
the two and was used for the recipe.

**Time and peak** (one recipe run, boat, seed 1, `/usr/bin/time -l`, guarded, including model load):

| variant | seconds | peak bytes | peak GiB |
|---|---|---|---|
| bf16 | 16.6 | 18966829608 | 17.66 |
| q8 | 17.0 | 17098589120 | 15.92 |

Same peaks as the earlier Replace runs at 1024² (17.57 / 15.92 GiB), so the recipe changes nothing for memory.
Per extra seed with the models loaded: 13.4–16.7 s (bf16). q8 also gave the boat (seed 1, one run only).
Not tested: q4, other images and masks, a mask on an object to be replaced (here the mask was on background),
`maskCropPadding`, and Remove.

## M1 engine check

Measured 2026-12-21 for plan Task 9b, same M5 Pro 64 GB, through the app's own code: `MLXImageEngine`
(`Sources/ImagenEngineMLX`) inside `JobRunner` (styled prompt → selection → memory guard → crop around the mask →
engine → blend back at full size → PNG). Models: the spike's files, each SHA-256-checked against the catalog and
hard-linked into a temporary store laid out by the catalog's `installPath`s, `.imagen-complete` markers written only
after the check. Test: `MLXSmokeTests.testReplaceAndRemoveThroughJobRunner` (opt-in, see README "Tests").
Images: `~/Pictures/imagen-m1-check/` (outside the repo), named `<variant>-<task>-s<seed>.png`.

Photo: the 1024² park bench (`source-bench.png`); mask painted with brush strokes over the whole bench
(x 110, y 470, 840 × 400), so the object to change is inside the mask. Forced tier medium → q8, large → bf16, both
at 1024 for edits. JobRunner's crop for this mask is 1024 × 768 (the full width, rows 256–1024). Seconds are wall
time of `JobRunner.run` from the test's `check …` log lines. Pass 1 is the first run of the test, pass 2 a second
identical run of the whole test (same seeds, same images) after a refactor; in each pass the first row of each variant
(seed 1 Replace) includes loading the model, the others reuse the loaded pipeline.

| variant | task | seed | seconds, pass 1 / pass 2 | pixels > 32 px from the mask changed | result |
|---|---|---|---|---|---|
| q8 | Replace "a small wooden boat" | 1 | 12.2 / 12.9 | 0 | rowing boat in the mask, on a pond the model added around it |
| q8 | Replace | 2 | 10.7 / 12.0 | 0 | boat on a pond with reeds |
| q8 | Remove | 1 | 10.8 / 13.7 | 0 | bench gone, plain lawn |
| q8 | Remove | 2 | 11.6 / 13.8 | 0 | bench gone, but a mound of earth fills the mask |
| bf16 | Replace | 1 | 14.4 / 11.8 | 0 | boat on a pond (same composition as q8) |
| bf16 | Replace | 2 | 13.2 / 13.0 | 0 | boat on a pond with reeds |
| bf16 | Remove | 1 | 13.8 / 11.3 | 0 | bench gone, plain lawn |
| bf16 | Remove | 2 | 14.4 / 11.5 | 0 | bench gone, mound of earth |

Replace: **4 of 4** put the boat inside the mask, with no seam; the model adds water so the boat makes sense on a
lawn. Pixels away from the mask stay byte-identical (blend). Remove with the fixed fill prompt
(`ProfilePreset.removeFill`): **4 of 4 removed the bench, 2 of 4 left plausible background**; seed 2 (both variants)
invented a mound of earth in its place.

**Remove by instruction instead** (the crop sent as `.instruct` at 1024 × 768, blended back with JobRunner's
feather; same seeds and variants; images `instruct-<prompt>-<variant>-s<seed>.png`):

| prompt | bench removed | notes |
|---|---|---|
| "remove the object" (generic, what Remove could send) | 2 of 4 | seed 1 (both variants) redraws the bench in place |
| "remove the bench" (names the object) | 4 of 4 | clean lawn every time, best of all runs |

**Decision: Remove keeps the inpainting path with the fixed fill prompt.** It always removed the object; the generic
instruction left it behind half the time. Its weakness is an invented filler object on some seeds (the user can run
it again). Naming the object works best, which Remove can't do because it ignores the prompt; an optional "what to
remove" text (sent as an instruction, `remove the <text>`) is a candidate for later.

**Cancellation through the engine.** First version (commit 4dcb4c8): the cancellation handler called `clearAll()`
on another task. Cancel after step 1 worked (3.2 s), but review found two faults, and the GPU confirmed the second
is worse than expected: `clearAll()` raced with the running generation on the package's `@unchecked Sendable`
pipeline, and a cancel before the denoising loop let the package lazily reload what was freed. Cancelling 0.3 s after
start (during load / prompt encoding) **crashed the process**: `Flux2Pipeline.swift:1438: Fatal error: Unexpectedly
found nil while unwrapping an Optional value`.

Current design (package source checked: `onProgress` is called synchronously inside the denoising loop, on the
generation's own task, after each step; there is no synchronous public unload, `clearAll()` is async and hops to
the main actor for the text encoder):

- The Task's cancellation handler only sets a flag (`CancelSignal`); it never touches the pipeline.
- The flag is checked after waiting for the engine's gate (cancel while queued → `CancellationError`, the loaded
  pipeline untouched) and after `loadModels()`.
- In the step callback, once the flag is set, the callback runs `clearAll()` and **blocks until it finishes**
  (semaphore), so the loop is parked at a known point while the models are freed; it then throws
  `generationCancelled` at the next step's `guard let transformer`. Never after the last step: the package decodes
  with `vae!` right after it, so that run finishes and the engine drops the result (pipeline kept loaded).
- After the package throws, the engine awaits a full `clearAll()` before releasing its gate, so the next job never
  overlaps an unload; the next run builds and loads a new pipeline.
- Cost: a cancel during load or prompt encoding stops after the first step, not immediately. The blocked callback
  holds one cooperative thread for the length of `clearAll()` (well under a second).

GPU checks (q4, 1024², 8 steps, `MLXSmokeTests`): cancel after step 1 → `CancellationError` 2.9 s later, the next
run on the same engine made a 256² image; cancel 0.3 s after start (no step reported yet) → stopped 4.6 s after start
with 1 of 8 steps reported, against 24.3 s for a full run from a fresh engine.

Smoke test (`testGeneratesSmallImage`, q4, 256², 4 steps): 8.0 s including model load, a correct image
(`smoke-q4-256.png`).
