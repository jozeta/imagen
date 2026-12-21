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
- The package needs **macOS 15** (`platforms: [.macOS(.v15)]`); whether the app adopts that is an open decision (see "Open decisions for the owner").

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

## Open decisions for the owner

These are undecided. Tasks 3 and 9 must not adopt any of them (no `.macOS(.v15)`, no tier change, no change
to the q8 choice) until the owner decides.

1. **macOS 15 minimum.** flux-2-swift-mlx declares `platforms: [.macOS(.v15)]`; the spec says macOS 14+
   (Constraints, Approaches table). Options: raise the app's minimum to macOS 15, or find/fork a way to run on
   14 (not attempted; the package's code was not checked for macOS 15-only APIs).
2. **q8 from a single-maintainer repo** (`aydin99/FLUX.2-klein-4B-int8`). The risk is bounded: the files are
   pinned to a revision and SHA-256, ungated, and Apache-2.0 per the model card; the worst case is the repo
   disappearing, which breaks new q8 downloads only. Alternative: drop q8, so Medium uses q4 or bf16.
   Measured trade-off at 1024² (default settings): q8 t2i 14.7 s / 15,226,357,896 B (14.18 GiB), worst task
   17,097,524,184 B, download 8,334,214,451 B; q4 13.7 s / 13,279,168,192 B (12.37 GiB), worst task
   17,097,130,920 B, download 10,196,526,161 B; bf16 14.7 s / 18,862,873,248 B (17.57 GiB), worst task
   20,519,426,888 B (19.11 GiB), download 12,207,662,733 B. Speed is the same; q8 is the smallest download and sits
   between q4 and bf16 in text-to-image memory, with Replace equal to q4. Image quality between q4 and q8 was
   not compared. (Untested third option: qint8 quantized on the fly from the bf16 files, at the bf16 download size.)
3. **Peak memory vs the 16 GB floor.** q4 and q8 Replace peak at ≈17.1e9 B (15.92 GiB) at 1024², even with the
   package's 16 GB settings (q4 low: 17,098,015,728 B); a real 16 GB Mac was never tested. Options and data:
   - Raise the minimum to 24 GB: every measured q4/q8 run at 1024² stays ≤ 15.92 GiB, which leaves headroom on
     24 GB; Small tier disappears.
   - Keep 16 GB with smaller sizes on Small: q4 low t2i at 768² 8,461,829,896 B (7.88 GiB), at 512²
     5,117,740,928 B (4.77 GiB); q4 low Replace at 768² still 12,200,002,472 B (11.36 GiB), so edits on Small would
     need ≤ 512² or less (not measured) and real-device testing.
   - Either way, a pre-quantized int4 export (avoids loading the 7.75 GB bf16 transformer first) might lower q4
     peaks; untested.

## Moves to M2

- **Qwen-Image text to image** (and Qwen-Image-Edit): no candidate runs Qwen-Image. In M1 the Text profile and
  instruction edits use FLUX.2 Klein 4B on every tier.

Masked Replace/Remove and Edit by instruction stay in M1.
