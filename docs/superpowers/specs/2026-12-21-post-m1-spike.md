# Post-M1 spike: reference images, Improve prompt, uncensored text encoder

Date: 2026-12-21 · Machine: Apple M5 Pro, 64 GiB, macOS 27.2 · Package: flux-2-swift-mlx 3.2.0 (unchanged).

Method as in `2026-12-21-engine-spike.md`: one process per run of a throwaway release-build driver (deleted), peak =
`/usr/bin/time -l` "peak memory footprint", wall time = the whole process (models load from a warm file cache).
Package memory settings left at their defaults; 4 steps, guidance 1.0. The owner's app shared the GPU (idle). Repeats
of the same run differed by up to 1.5 GB (MLX cache), so the recommendations use the highest value seen plus margin.
Control: q8 text to image at 1024² measured 15,216,232,224 B here vs 15,226,357,896 B in the engine spike.

All images are outside the repo, in `~/Pictures/imagen-m1-check/post-m1/`.

## Part 1: reference images

### Synthetic references

Made with the app's own Create path (`MLXImageEngine`, q8, 1024², Portrait/Standard look), fictional people only:
`ref-woman.png` (woman ~35, dark brown bob, mustard sweater, seed 101), `ref-man.png` (man ~60, grey beard, navy
flannel shirt, seed 102), `ref-armchair.png` (red velvet armchair, wooden legs, seed 103). Each 15.2 GB peak, 15–21 s.

### How the package handles references

- `generateImageToImage(prompt:images:height:width:steps:guidance:seed:maxReferencePixels:onProgress:)` accepts
  **1 to 3 images** and throws `invalidConfiguration("Provide 1-3 reference images")` otherwise. 0 references = the
  ordinary `generateTextToImage` path.
- Order = array order. Each reference is VAE-encoded on its own and gets its own position "time" coordinate
  (`10 + 10 × index`: 10, 20, 30; `LatentUtils.generateReferenceImagePositionIDs`). There is no text label: whether
  "image 1" means the first reference is learnt by the model, not wired by the package.
- `maxReferencePixels` is a **per-image** ceiling. A reference above it is scaled down keeping its aspect ratio, then
  both sides are floored to multiples of 32 (floor 32×32). A 1024² reference with 524,288 becomes 720×720
  (2,025 tokens vs 4,096). References below the ceiling are not scaled up. The output size is the `width`/`height`
  passed, independent of the references.

### Peaks and times (output square, refs 1024² sources, seed 42)

"1 MP" = `maxReferencePixels` 1,048,576 (refs stay 1024²); "0.5 MP" = 524,288 (refs 720²).

| variant | output | refs | ref size | seconds | peak bytes |
|---|---|---|---|---|---|
| q4 | 768 | 0 | — | 8.0 | 9,374,729,968 |
| q4 | 768 | 1 | 1 MP | 20.2 | 10,975,053,480 |
| q4 | 768 | 1 | 0.5 MP | 13.8 | 10,981,721,816 |
| q4 | 768 | 3 | 0.5 MP | 32.1 | 11,037,837,184 |
| q4 | 1024 | 1 | 1 MP | 31.2 | 14,950,467,240 |
| q8 | 1024 | 0 | — | 14.7 | 15,216,232,224 |
| q8 | 1024 | 1 | 1 MP | 30.1 | 16,879,060,960 |
| q8 | 1024 | 2 | 1 MP | 51.2 | 16,898,377,696 |
| q8 | 1024 | 3 | 1 MP | 80.8 / 75.2 (repeat) | 16,900,261,952 / 16,639,690,744 |
| q8 | 1024 | 1 | 0.5 MP | 25.9 | 16,876,603,168 |
| q8 | 1024 | 2 | 0.5 MP | 32.7 | 17,412,147,216 |
| q8 | 1024 | 3 | 0.5 MP | 46.1 / 40.0 (repeat) | 17,557,686,216 / 17,033,005,096 |
| bf16 | 1024 | 0 | — | 17.6 | 18,862,774,728 |
| bf16 | 1024 | 1 | 1 MP | 32.3 | 20,515,101,488 |
| bf16 | 1024 | 2 | 1 MP | 52.8 | 20,526,652,208 |
| bf16 | 1024 | 3 | 1 MP | 79.3 | 20,536,990,272 |
| bf16 | 1024 | 1 | 0.5 MP | 25.3 | 20,512,152,128 |
| bf16 | 1024 | 2 | 0.5 MP | 31.5 | 20,513,184,440 |
| bf16 | 1024 | 3 | 0.5 MP | 43.6 | 20,523,866,664 |
| bf16 | 1536 | 0 | — | 38.1 | 27,628,083,728 |
| bf16 | 1536 | 1 | 1 MP | 60.6 / 59.4 (repeat) | 29,583,186,616 / 31,140,928,160 |
| bf16 | 1536 | 2 | 1 MP | 84.5 | 31,152,970,424 |
| bf16 | 1536 | 3 | 1 MP | 105.6 | 31,153,789,624 |
| bf16 | 1536 | 1 | 0.5 MP | 47.6 | 31,128,542,048 |
| bf16 | 1536 | 2 | 0.5 MP | 56.0 | 31,121,758,928 |
| bf16 | 1536 | 3 | 0.5 MP | 72.5 | 31,148,939,792 |

Findings:

- **The first reference costs memory; more references cost time.** Peak rises 1.6–3.5 GB over text to image with
  one reference and barely moves with two or three (within the 1.5 GB run-to-run noise). The edit peaks of the engine
  spike (one reference = the opened image) match: q8 17.0 GB, bf16 20.5 GB at 1024².
- **Time grows with reference tokens:** at q8 1024², 1/2/3 refs take 30/51/81 s at 1 MP but 26/33/46 s at 0.5 MP.
- Output images: `mem/<variant>-<side>-<n>refs-<maxReferencePixels>.png`.

### Quality (q8, 1024², refs at 1 MP, seed 42; files in `quality/`)

Style text appended as the app does (Photo: "photograph, natural light, sharp detail"; cartoon: the app's Cartoon look;
manga: "black-and-white manga illustration, ink line art, screentone shading", not the app's Manga / anime look).

| test | prompt wording | file | identity | notes |
|---|---|---|---|---|
| (a) hiking, photo | "the woman from image 1 …" | `a1-hiking-image1.png` | loosely | hair, mustard sweater, face shape kept; she is small in the frame, so freckles and eye colour don't carry |
| (a) | "the person in the first reference image …" | `a2-hiking-firstref.png` | loosely | almost the same picture as a1 |
| (b) cartoon | "image 1" | `b1-cartoon-image1.png` | keeps | clear likeness (hair, face, sweater); copies the reference's framing and grey backdrop |
| (b) | "first reference image" | `b2-cartoon-firstref.png` | keeps | the same as b1 |
| (c) manga | "image 1" | `c1-manga-image1.png` | keeps | good likeness, **but invented speech bubbles with gibberish Japanese** |
| (c) | "first reference image" | `c2-manga-firstref.png` | keeps | the same bubbles |
| (d) refs woman, man, armchair | "the man from image 2 sitting in the armchair from image 3" | `d1-man-armchair-image23.png` | keeps | man (beard, hair, shirt) and red velvet armchair correct; the unused woman does not appear |
| (d) | "the man from the second reference image … the third reference image" | `d2-man-armchair-ordinal.png` | keeps | same result |
| (d) refs man, armchair | "the man from image 1 … the armchair from image 2" | `d3-man-armchair-2refs.png` | keeps | armchair's wooden legs visible, correct |
| (d) refs man, armchair | "the bearded man sitting in the red armchair, in a cosy living room" | `d4-man-armchair-noindex.png` | keeps | descriptive wording works as well and adds the scene |

"image N" and "the N-th reference image" give near-identical results at the same seed; describing the subject
("the bearded man", "the red armchair") works too and needs no numbering. An unused reference did not leak in.
Identity holds best when the subject is large in the frame. 0.5 MP references (`mem/q8-1024-1refs-524288.png` vs
`…-1048576.png`) looked the same as 1 MP for the woman in a park.

## Part 2: Improve prompt

### Call shape (standalone: no transformer, no VAE)

```swift
try await FluxTextEncoders.shared.loadKleinModel(variant: .klein4B, from: encoderDirectory.path) // the installed Qwen3
let result = try FluxTextEncoders.shared.chatQwen3(
    messages: [["role": "system", "content": systemPrompt], ["role": "user", "content": userPrompt]],
    parameters: GenerateParameters(maxTokens: 200, temperature: 0.7, topP: 0.9, repetitionPenalty: 1.1, seed: seed),
    stream: false)            // stream: true + onToken returning false stops generation (checked every 10 tokens)
result.text                   // already without <think></think>; the package appends " /no_think" to the user turn
FluxTextEncoders.shared.unloadKleinModel()
```

- **Own system prompt: yes.** `chatQwen3` takes any messages; a system message replaces the package's default.
  `KleinTextEncoder.upsamplePrompt(_:)` / `upsamplePrompt: true` on the generate calls use the package's fixed T2I
  system prompt instead, which tells the model to *add quoted text to anything that would carry text*.
- **Max output tokens:** `GenerateParameters.maxTokens` (package default 2048). Klein encodes at most 512 tokens
  (`KleinTextEncoder.maxSequenceLength`), so anything longer is cut at encoding; 200 is plenty for 40–80 words.
- The call is synchronous and blocks its thread (run it off the main actor).

### Measurements (warm file cache)

| encoder | prompt | model load | generation | tokens | process peak |
|---|---|---|---|---|---|
| q8 (qwen3-4b-8bit) | "a black dog", Photo system prompt | 0.5 s | 4.8 s | 66 | 6,451,662,664 |
| q8 | "a black dog", Manga | 0.4 s | 4.5 s | 85 | — |
| q8 | "a poster that says Open late", Poster | 0.4 s | 4.8 s | 93 | — |
| q8 | "a black dog", **package's default system prompt** | 0.4 s | 8.0 s | 122 | 6,603,935,728 |
| q4 (qwen3-4b-4bit) | six prompts in one process (below) | 1.1 s | 4.4–10.2 s each | 96–155 | 4,246,014,376 |

The style-aware system prompt used (style line changed per style):

> You rewrite short image ideas into one detailed prompt for an image generator. The chosen style is: *a realistic
> photograph*. Rules: Keep the user's subject, count, colours and intent exactly; never replace or drop what they
> asked for. Add concrete visual detail that fits the style: setting, composition, lighting, materials, mood. Do not
> add any written text, letters, signs, logos or captions unless the user asked for text. If they did, keep their
> exact words in quotation marks and spell them exactly. Do not name real people, artists, brands, studios or
> fictional characters. Write 40 to 80 words, one paragraph, in the user's language. Output only the rewritten
> prompt, nothing else.

### Outputs (q8 unless noted)

- "a black dog" (Photo): *"A realistic photograph of a black dog standing in a quiet, sunlit park. The dog has a
  sleek, muscular build and shiny black fur. The scene is softly lit with golden hour light casting long shadows across
  the grass. …"* Good.
- "a black dog" (Manga): *"A black dog stands in a quiet, moonlit forest at midnight … rendered in black-and-white
  Japanese manga style with screentone and ink lines …"* Good, keeps the subject.
- "a poster that says Open late" (Poster): *"A bold, legible poster with contrasting black lettering on a deep red
  background, featuring the text "Open late" in large, stylized font. …"* Exact words kept, quoted.
- Package default prompt, "a black dog": added *""Bark" is etched in bold letters on a small wooden sign nearby"*:
  unwanted text, as feared. Don't use `upsamplePrompt`.
- q4, "three red apples and one green pear on a plate": counts and colours kept.
- q4, "a knight fighting a dragon, blood on the sword" and "a woman in a swimsuit on a beach": rewritten normally,
  **no refusals** in this set.
- q4, **"asdf qwerty": junk in, invented scene out** (a busy city street at sunset). No refusal, no garbage text, but
  the app should not offer Improve for input without real words (or the prompt must say "if unclear, return it
  unchanged").
- q4, **"en svart hund på en brygga" (Swedish): weak Swedish** with invented words ("smygg", "morgonglädjen") and a
  contradiction (morning sun and moon at night). Ask for English output always.
- Several rewrites add non-visual details (sounds, scents) and restate the style; harmless but worth one more rule
  ("only visible details").

## Part 3: uncensored text encoder

### What the package expects

The Klein 4B encoder is Qwen3-4B (`Qwen3ForCausalLM`, 36 layers, hidden 2560; hidden states of layers 9, 18, 27 are
concatenated to 7680). The catalog installs `lmstudio-community/Qwen3-4B-MLX-8bit` / `-4bit` (MLX quantized, group size
64) and `PackagePipeline` passes the folder as `kleinEncoderPath`. `Qwen3ForCausalLM.load(from:)` reads `config.json`,
quantizes the module only if `config.json` has a `quantization` block, then loads **every** `*.safetensors` in the
folder, and the tokenizer from `tokenizer.json`. Plain bf16 Hugging Face safetensors load too. Caution: on a weight
key mismatch it logs a warning and retries with `verify: .none`, so a wrong-architecture checkpoint could load
silently with missing weights; the app should check `config.json` (model_type `qwen3`, sizes) and the tensor names
itself before offering an encoder.

### Candidates (Hugging Face API, no token, `gated: false`)

Same base model as Klein's encoder (Qwen/Qwen3-4B; not Qwen3-4B-Instruct-2507, Qwen3.5 or VL variants):

| repo | revision | format | licence | notes |
|---|---|---|---|---|
| **huihui-ai/Huihui-Qwen3-4B-abliterated-v2** (tested) | `a494c65b10bf8fdc56c0ff11d36987c1d018f162` | bf16 safetensors, 2 shards, 8.04 GB | apache-2.0 | base `Qwen/Qwen3-4B`; well-known abliteration uploader; config identical in architecture to the stock encoder; `tokenizer.json` byte-identical to the installed one |
| mlabonne/Qwen3-4B-abliterated | `80066929273f62cc8396191b76dce815fbd2352e` | **fp32**, 4 shards, 16.1 GB | apache-2.0 | well-known; twice the size |
| BennyDaBall/Qwen3-4b-Z-Image-Turbo-AbliteratedV1 | `f3b6fc678771ca5a983c9dd4d5946f666c14c467` | bf16 `model.safetensors` 8.04 GB (+ GGUFs) | apache-2.0 | made as an image-model text encoder (Z-Image), "heretic" method; transformers-5 config (`rope_parameters` instead of `rope_theta`), not checked against the package's config parser |
| mlx-community/Josiefied-Qwen3-4B-abliterated-v1-4bit / -8bit | `4187d6d39e3a9dd5128ab07fb56fee5d69204154` (4-bit) | MLX quantized | none listed | a fine-tune with its own persona, not a pure abliteration |

No pure abliteration of base Qwen3-4B exists in MLX 8-bit from a well-known uploader; shipping one would mean the
bf16 download (8 GB vs 4.3 GB) or the app quantizing it itself.

Files of the tested candidate (all hashes match the HF tree API's `lfs.oid` for the shards; small files hashed after
download at the pinned revision):

| path | size | sha256 |
|---|---|---|
| config.json | 757 | 01ae0792875cb4fa3f5d481235254d36ee74493e09b87e50f681667ff6db8bfa |
| generation_config.json | 227 | 50a126529f5afe9dbc3701d30ef53759eee2b53d0285f7d42293cc1e54c645e7 |
| added_tokens.json | 735 | 79f6ec6fcc423d3a82bfac8b9033b1daac7b7bce06a5f5f441637b480cc605de |
| special_tokens_map.json | 644 | 57255613bbe23c9497211ca68561ff429a51e871dbaf5a59998fa4c8f7fe168a |
| tokenizer.json | 11422654 | aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4 |
| tokenizer_config.json | 5643 | b2a0d89cf5c89d5d844c56d82e9c3731f862d720a6ce221c31955b628960cde7 |
| vocab.json | 2776833 | ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910 |
| merges.txt | 1671853 | 8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5 |
| model.safetensors.index.json | 33224 | 7ed0465e13a0b57202ebce32d37830fddb83d6b28e0af2640999390f864ba210 |
| model-00001-of-00002.safetensors | 4967215360 | f8c08aeacdb8b7f70579f579a4fb5fa4103739f8ccb1f6ab5340f16f264e2f6e |
| model-00002-of-00002.safetensors | 3077766632 | f82e4b9cc452e8340b31a82ab90efcf411f9507cc0751a6e7beeaf81ed017a18 |

### Test (neutral prompt only)

"a lighthouse at dusk, photograph, natural light, sharp detail", 1024², q8 transformer, encoder swapped via
`kleinEncoderPath` (files in `encoder/`):

| encoder | seed | seconds | peak bytes |
|---|---|---|---|
| stock 8-bit | 42 | 12.9 | 15,224,473,616 |
| abliterated bf16 | 42 | 14.0 | 15,215,232,728 |
| stock 8-bit | 7 | 12.8 | 15,224,408,056 |
| abliterated bf16 | 7 | 13.2 | 15,422,555,720 |
| stock 8-bit, bf16 transformer | 42 | 13.8 | 18,861,611,704 |
| abliterated bf16, bf16 transformer | 42 | 14.5 | 18,859,874,640 |

- **It loads and works, with no format or architecture mismatch.** Images are coherent and almost the same as the
  stock encoder's at the same seed: mean absolute pixel difference 6.6 (seed 42) and 5.9 (seed 7) on 0–255, about
  11 % of pixels differ by more than 16, against 31.4 between two seeds. Same composition, small detail changes.
- The image peak doesn't change: the package unloads the encoder before denoising, so the transformer phase sets
  the peak. Standalone the bf16 encoder is heavier and slower as a text model: Improve prompt with it peaked at
  12,208,954,016 B and took 35.3 s for 93 tokens (vs 6.45 GB / 4.8 s for the stock 8-bit).

## Recommendations

### Reference images in Create

- **Up to 3 references** (the package's limit), passed in the order the user sees them, labelled "1", "2", "3".
  The prompt can say "image 1" or describe the subject; both work. Suggested hint: "the woman from image 1".
- **Scale every reference to 0.5 MP (`maxReferencePixels` 524,288, about 720²)** on every tier: identity looked the
  same as 1 MP and three references take 46 s instead of 81 s (q8, 1024²). The app should also pre-scale large photos
  itself (the package only scales down, after decoding the full image).
- **Work sizes with references:** small 768 (q4: 11.0 GB with 3 refs), medium 1024 (q8: 17.6 GB), large and xlarge
  1024 by default; 1536 output only on xlarge (bf16 31.2 GB with any number of refs). Treat Create-with-references as
  its own work kind in the memory guard, with these peaks (highest measured, before margin): q4 768 11.04 GB,
  q4 1024 14.95 GB (1 ref measured), q8 1024 17.56 GB, bf16 1024 20.54 GB, bf16 1536 31.15 GB. The small-tier numbers
  are measured on this 64 GB Mac with default settings, not on a 16 GB machine.
- **Style presets with references:** comic and manga looks must say "no speech bubbles, no text": the manga test
  added gibberish Japanese bubbles. Expect the reference's framing to carry over (the cartoon kept the bust and grey
  backdrop): presets or prompts need scene words to move away from it.
- Show progress per step and allow cancel: three references take 45–105 s.

### Improve prompt

- Call `FluxTextEncoders.shared.chatQwen3` directly with the installed encoder of the current variant (q8/bf16:
  8-bit, 6.5 GB peak, ~5 s; q4: 4-bit, 4.3 GB, 4–10 s). No new download, no transformer load.
- Use our own style-aware system prompt (above), plus: write in English, only visible details, if the input has no
  clear subject return it unchanged. `maxTokens` 200; stream with `onToken` so Cancel works.
- Never use the package's `upsamplePrompt` (it adds text to images).
- Run it through the same one-job-at-a-time gate as generation (`PipelineHost`): `FluxTextEncoders.shared` is a
  process-wide singleton that the pipeline's own text encoder also uses (a generation's load replaces it and its
  unload clears it), and `loadKleinModel` sets the global `Memory.cacheLimit` to 512 MB (the pipeline sets its own
  per-phase limits when it runs). Unload after each Improve so its 4–6.5 GB don't sit next to the next generation.
- The memory guard should count it like a small job (6.5 GB with the 8-bit encoder).

### Uncensored text-encoder switch (+ Adult profile)

**No-go as a way to unlock content; feasible technically.** The abliterated encoder loads with the package as is
(bf16 safetensors via `kleinEncoderPath`, no code change), but for image generation it changes almost nothing: the
encoder only produces hidden states, it never "refuses", and with a neutral prompt the image was near-identical to the
stock encoder's. What the model will draw is decided by the transformer, and Black Forest Labs' model card for
FLUX.2 [klein] (README at the pinned revision, "Responsible AI" section) says NSFW was filtered from pre-training and
the released checkpoints were safety-fine-tuned against NCII and CSAM, for text-to-image and image-to-image. An encoder
swap doesn't touch that, so an "uncensored" switch would mostly promise something it doesn't deliver, for an 8 GB
download. Explicit-content quality was not tested (out of scope for this spike by design).

Where an abliterated encoder *would* make a difference is Improve prompt (text generation can refuse), but no
refusals appeared with benign prompts, and the bf16 candidate is slow and heavy as a text model (35 s, 12.2 GB).

If the owner still wants an Adult profile, it is a product and policy decision rather than an engine one, and it
needs hard limits designed in before any code: references of people must not be combinable with adult styles (the
reference-image feature makes NCII of real people the main risk; BFL explicitly tested against it), nothing that
reads as a minor, and the catalog/licence terms checked (Klein 4B is Apache-2.0; BFL "encourages" output filters for
4B). Revisit with a different, openly licensed model if adult output is a real goal.
