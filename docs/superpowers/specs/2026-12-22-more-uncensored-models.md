# More Uncensored models: Turbo precisions, Z-Image Base, the realism fine-tune

Owner's request (2026-12-22): "add z-image base and the realism fine-tune", then "add more models, add a ranking like
good, better, best". The ranking (`ModelQuality`) is built; this note covers the Uncensored models that use it.

## What is added

| Model | Files | Steps / guidance | Quality | Notes |
|---|---|---|---|---|
| Z-Image Turbo (4-bit) | today's download | 8 / 0 | Good | renamed from "Z-Image Turbo" |
| Z-Image Turbo (bf16) | same files | 8 / 0 | Best | the transformer kept at bf16 |
| BEYOND REALITY (8-bit) | Turbo's + its own 12.3 GB transformer | 8 / 0 | Best | photo look: used for Uncensored photo only |
| Z-Image Base (8-bit) | Turbo's + Base's 12.3 GB transformer and scheduler | 28 / 4 | Better | a fixed negative prompt; about 7× slower than Turbo |

- **Shared files:** Base's text encoder, VAE and tokenizer are byte-identical to Turbo's (SHA-256 checked 2026-12-22), so
  Base and the realism model list Turbo's component first and their own transformer component second. Their download
  is only their transformer when Turbo is installed.
- **Pins:** `Tongyi-MAI/Z-Image` @ `04cc4abb7c5069926f75c9bfde9ef43d49423021` (Apache-2.0; `transformer/`, `scheduler/`);
  `linoyts/beyond-reality-z-image-diffusers` @ `5d973bd8a0e7075600fc566348935c690121e00c` (Apache-2.0, a diffusers
  conversion of Nurburgring/BEYOND_REALITY_Z_IMAGE on Turbo; its root `config.json` and weights installed under
  `transformer/` with `installName`).
- **Peaks:** measured with `scripts/measure-zimage-peaks.sh` (`IMAGEN_ZIMAGE_VARIANT`), as for Turbo.

## How it runs

- `ZImageFolders` gets the snapshot (text encoder, VAE, tokenizer: the component with `text_encoder/`) and the
  transformer folder (the variant's last component with `transformer/`); the scheduler comes from the transformer
  folder when it has one (Base: shift 6.0), else the snapshot (Turbo: 3.0).
- Catalog `guidance` (Z-Image only, default 0). Above 1 the driver runs classifier-free guidance with a fixed negative
  prompt (`ZImageNegativePrompt`: low quality, blurry, deformed hands and faces, extra limbs, watermark, text), never
  shown or editable yet; a negative-prompt field is a later step (feature 9).
- Catalog `photoOnly` (realism model): picked for Uncensored photo only; Uncensored painting and illustration skip it.

## Calls I made (owner to check)

- Base and the realism model only at 8-bit, not 4-bit or bf16, to keep Settings → Models short.
- Base ranked Better, not Best: it is the less polished, more varied and controllable model (Tongyi's own framing);
  its draw is the negative prompt and variety, at about 7× Turbo's time.
- The realism model ranked Best and photo-only. Whether it makes adult images as well as Turbo is not verified yet.
- Content limits unchanged: every Uncensored model is text-only and runs the same prompt checks.
- Turbo at 8-bit was measured and dropped: slower than bf16 at about the same memory (52.9 GB at 1024).
