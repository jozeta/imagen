# LaMa for Remove (short design)

Owner's request (2026-12-22, 22:46): "add LaMa for Remove". Built without questions (standing instruction).

## Why

Remove today is FLUX.2 Klein editing the crop by instruction ("remove the lamp post"): 10–40 s and several GB, and
it sometimes paints something new in. LaMa (big-lama, Apache-2.0) is made for exactly this: it fills the brushed area
from its surroundings in a fraction of a second with about 1.3 GB.

## Spike (this Mac, M5 Pro)

`mlboydaisuke/LaMa-CoreML` at `5ed76e3799ab4cad31381750d29880c267477e18` (Apache-2.0, conversion of advimman/lama):
one `LaMa.mlpackage`, inputs `image` (800×800 BGRA) and `mask` (800×800 one-channel, white = fill), output `output`
(800×800 BGRA), fp32 weights (215 MB). Compute units `.all` as the card says. Load + compile 1.5 s, first run 1.8 s,
then 0.23 s; process footprint peak 1.32 GB. The lighthouse in a Beyond Reality test image was removed cleanly.

## Approaches

1. **LaMa first, FLUX for people (chosen).** LaMa is a fourth engine (`coreml-inpainter`), used for Remove whenever it
   is installed and the brushed area isn't a person; a person stays FLUX's "remove the person" (the content rule that
   Remove never undresses anyone needs the whole person removed, which a texture fill can't do).
2. LaMa only. Simpler, but removing a person would fill only the brushed part of them.
3. A setting to choose. More UI for a choice the app can make itself (the studio never asks for a model).

## Design

- Catalog: component `inpainter-lama` (role `inpainter`, installPath `inpainters/lama`, the three package files with
  their SHA-256), variant `lama` ("LaMa", engine `coreml-inpainter`, `fp32` (new quantization), quality good, tasks
  `[remove]`, one sizeless `erase` peak). An inpainter variant lists only `remove`.
- `WorkKind.erase`: sizeless (one peak at side 0): 1.32 GB measured × 1.25 = 1,651,250,000 bytes (SAM's rule).
- `ModelSelector`: kind `.erase` picks among inpainter variants; FLUX's Remove never picks one.
- `FeatureAvailability`: Remove is available with FLUX or LaMa; the banner still recommends FLUX's model.
- `JobRunner`: after naming the brushed area (and the content limits), a Remove the job named itself, whose name isn't
  the person, runs on LaMa when one is present: `EditInput.engineWork(side: 800, erasing: true)` gives the crop and
  the grown blend mask (`.inpaint`), the inpainter fills it, and the usual finish (colour match, feathered blend at full
  size) puts it back. Anything else goes to FLUX as before. A missing FLUX for a person is `modelMissing`.
- `InpaintEngine` protocol in ImagenCore; `CoreMLInpaintEngine` in ImagenEngineCoreML (one model kept, one job at a
  time, `CompiledModelCache`, `.all` then `.cpuOnly` once if a prediction fails, I/O checked on load). The memory guard
  frees it with the upscaler and segmenter when a plan doesn't fit.
- The crop is stretched to 800×800 and back (my call: LaMa is convolutional and the crop is near square; padding would
  waste the model's resolution).
