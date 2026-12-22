# Spike: Z-Image Turbo as a second engine (2026-12-22)

Question: could Z-Image Turbo (Tongyi-MAI, 6B, Apache-2.0, ungated, no safety statement on its model card) power an
optional adult mode, the best fit found by the model research of 2026-12-22 (FLUX.2 Klein is safety-tuned against
nudity, and an abliterated text encoder changed nothing: `2026-12-21-post-m1-spike.md`)? Only ordinary prompts were run.

## Setup

- Package: `xocialize/z-image-swift` @ `f7c22ed92ac4e35dab0f9c110812f2dfa981150f` (MIT, 2026-11-09), its
  `zimage-cli --pkg-e2e turbo` (the real `load → run → decode` surface), release build.
- Weights: `mlx-community/Z-Image-Turbo-bf16` @ `0855b22d6384adae91cc365621c7c8f12c602070` (Apache-2.0, ungated,
  20.5 GB: transformer 12.3 GB bf16, Qwen3-4B text encoder 8.0 GB bf16, FLUX.1 AE 0.17 GB). The official
  `Tongyi-MAI/Z-Image-Turbo` holds the transformer in fp32 (24.6 GB, 32.9 GB in all).
- Mac: M5 Pro, 64 GB, macOS 27.2.1. 8 steps, no CFG, seed 42 / 7.

## Results

| Run | Resident after load | MLX peak in run | Process peak footprint | Run |
|---|---|---|---|---|
| int4 DiT, 768² | 11.3 GB | 17.9 GB | 31.0 GB | 13 s |
| int4 DiT, 1024² | – | 23.1 GB | 42.7 GB | 36 s (cold) |
| bf16, 1024² | 19.5 GB | 31.3 GB | 51.4 GB | 31 s |

Klein 4B q4's catalog peaks for comparison: 8.9 GB at 768, 12.4 GB at 1024. int4 quantizes only the DiT; the 8 GB
bf16 text encoder stays. The package README's "~6 GB pipeline (16 GB Mac)" and "~13 s" at 1024 did not hold here.

Quality (lighthouse photo, elderly portrait, cartoon fox, a sign "OPEN 7 DAYS", int4, 1024²): on a par with Klein;
lettering spelled correctly. Adult capability was not tested.

## Fit with imagen

- **macOS 26 minimum** (`platforms: [.macOS(.v26)]`); imagen supports macOS 15+. The engine would have to be
  conditional (`#available`) or raise the app's minimum.
- Builds beside `flux-2-swift-mlx` 3.2.0 in one package (resolves to imagen's mlx-swift 0.33.0, mlx-swift-lm
  3.33.0, swift-transformers 1.4.0); the `ZImage` product alone still pulls the maintainer's engine packages
  (22 pins in all).
- Text to image and image to image only; no masked edit. LoRA support exists only for the package's own
  NitroFusion2 speed LoRA (PEFT/diffusers keys), not as a general feature.
- Single maintainer.
- Memory: about twice Klein's at the same size, so no 16 GB (Small tier) Mac could run it at 768 without work the
  package doesn't do (quantizing the text encoder, unloading it before denoising, tiled decode). Its peaks would need
  measuring per tier like Klein 9B's.

## Verdict

Technically workable and good quality, but costly for what it adds: a second engine that needs macOS 26 and 2× the
memory, for a model whose adult capability is reportedly weak and untested here. Not planned. Revisit if the owner
wants it anyway, or if a smaller, permissive, MLX-Swift model appears.
