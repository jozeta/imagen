# Reference images and Improve prompt: design and plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Create can use up to three reference images ("use that face", "make it a cartoon", "the man in that
chair"), and a ✨ Improve button rewrites the prompt into a fuller one with the encoder that is already installed.

**Architecture:** Both run on FLUX.2 Klein 4B through the existing engine. References use the package's
image-to-image call with 1–3 images (spike: `generateImageToImage(images:…maxReferencePixels:)`); Improve runs the
installed Qwen3 text encoder on its own (`FluxTextEncoders.shared.loadKleinModel` → `chatQwen3` → unload), through the
same one-job gate as generation. The UI never names a model; the memory guard decides every job.

**Tech Stack:** Swift 6 tools / Swift 5 mode, SwiftUI, flux-2-swift-mlx 3.2.0 (exact), Apple Vision (face detection),
Låda Glass.

**Spec:** owner's requests in conversation (2026-12-21: "add one or more images … use that face … carton, manga …
multiple images"; "a feature that helps generate a better prompt … small ai model"), the approved design
`docs/superpowers/specs/2026-12-21-imagen-design.md`, and the measurements in
`docs/superpowers/specs/2026-12-21-post-m1-spike.md` (binding numbers below come from it).

## Design

### Reference images (in Generate Image)

- An **Add images** button next to the prompt field (and drag-and-drop onto the prompt bar) adds up to **3**
  references, shown as small numbered thumbnails **1 2 3** above the prompt with a remove (×) on each and a
  reorder by drag. Order = the package's order. A caption explains: "Refer to them in your prompt, e.g. *the person in
  image 1 as a manga character*."
- Each reference is loaded through `ImageLoader` (same untrusted-file checks) and scaled to at most **0.5 MP**
  (`maxReferencePixels = 524_288`) before it reaches the engine, on every tier.
- Output sizes with references: small **768**, medium **1024**, large **1024**, xlarge **1536**; lettering styles
  1024 max as today. Aspect buttons work as in Create.
- Memory guard: a new work kind `.reference` with its own measured peaks (highest measured; the guard adds its 3 GiB headroom): q4 768
  11.04, q4 1024 14.95, q8 1024 17.56, bf16 1024 20.54, bf16 1536 31.15 GB. Same step-down rules.
- Style presets still apply (the profile style turns "the woman from image 1" into a watercolour etc.). Comic and
  Manga / anime presets get "no speech bubbles, no captions, no text" when references are present (spike: invented
  speech bubbles) — recheck with the real presets on the GPU.
- Progress shows steps; Cancel works as today (45–105 s with three references).
- **Hard limit (owner rule, always on):** if any reference contains a face (Apple Vision `VNDetectFaceRectanglesRequest`,
  on-device), prompts asking for sexual content or nudity are refused before the job starts, with a plain message.
  Prompts that sexualise minors are always refused, references or not. The word lists live in one tested file;
  no setting turns them off.
- History stores the references with the item (downscaled 0.5 MP PNG copies in the history folder's
  `references/` subfolder, removed with the item) so "Use again" restores them. PNG metadata records the count.
- Removing all references returns to plain Create.

### ✨ Improve prompt

- A ✨ button in the prompt field (⌘I) rewrites the prompt in place, streaming the text in; Cancel (Esc or the button)
  stops it and restores the original. ⌘Z after an improvement restores the original; history stores both
  (`prompt` = what was used, `originalPrompt` when it was improved).
- Engine: `ImageEngine.improve(prompt:style:onToken:) async throws -> String`, implemented in `PipelineHost` under
  the same gate as `run` (FluxTextEncoders is a process-wide singleton): load the installed Klein encoder of the
  variant the selector would pick, `chatQwen3` with our system prompt, `maxTokens: 200`, streaming, unload after.
  Never the package's `upsamplePrompt`.
- System prompt (one tested constant, style-aware by family): write in English; describe only what should be visible;
  keep the user's subject, quoted text exactly and in quotes, count and colours; add lighting, composition and
  detail fitting the chosen style; no sounds or smells; no new text or signs unless asked; if the input is unclear or
  not an image description, return it unchanged; output one paragraph, no preamble.
- Memory guard: counts as a small job (8-bit encoder 6.45 GB, 4-bit 4.25 GB; + margin). Disabled with the reason
  when the encoder isn't installed (Settings → Models feature column gains "Improve prompt").
- The same hard-limit check runs on the improved prompt before it is shown.

### Not in scope

Uncensored encoder switch and Adult profile (dropped after the spike: the model's own weights are safety-tuned, the
encoder swap changes nothing). Negative prompts (Klein runs without CFG).

## Global Constraints

- The studio never asks the user to pick a model; `ModelSelector` picks, `ImageEngine` runs. `PackagePipeline` is the
  only file that calls the package. Never let the package download; `compositeOnOriginal: true` stays for masked edits.
- Memory guard on every job, peaks from the catalog; work sizes as above.
- Untrusted files through `ImageLoader` only.
- Style presets never name artists, characters, studios, brands, fonts or foundries (test).
- Låda Glass components; keyboard accessible; 900 × 600 minimum window without clipping; 24-hour times.
- No AI attribution anywhere; CHANGELOG "Unreleased" lines for user-visible changes; README how-tos and screenshots.

## Review Focus

1. A reference with an unusual size (tiny 64 px, huge 100 MP, extreme panorama) → scaled within limits, never a crash.
2. Removing or reordering references while a job runs → the running job keeps its copy; the UI change applies next.
3. Improve pressed twice, or Generate pressed during Improve → one job at a time, the second waits or is disabled.
4. Faces + borderline words ("swimsuit", "bath") → no false refusal; explicit words → refused with the message.
5. History item from before this change (no references, no originalPrompt) still decodes.

---

### Task R1: core — references in jobs, memory guard kind, limits

**Files:** `Sources/ImagenCore/Engine/{ImageEngine,JobRunner}.swift`, `Selection/MemoryGuard.swift`,
`Catalog/ModelCatalog.swift`, `Resources/catalog.json`, new `Safety/ContentLimits.swift`,
new `Imaging/FaceDetector.swift`, `Profiles/ProfilePreset.swift`, `History/HistoryStore.swift`, tests.

**Interfaces:**
- `JobRequest.references: [CGImage]` (0–3); `WorkKind.reference`; catalog peaks per variant/side for `reference`.
- `ContentLimits.check(prompt: String, referencesHaveFace: Bool) -> ContentLimits.Verdict` (`.allowed` /
  `.refused(Reason)`); `FaceDetector.containsFace(_ image: CGImage) async -> Bool`.
- `EngineWork.create(references:)` carries scaled refs; `ReferenceScaling.scaled(_:maxPixels:) -> CGImage`.
- `HistoryItem.references: [String]` (relative file names), `originalPrompt: String?`; old items decode.

- [ ] Tests first: guard picks `.reference` peaks; >3 refs rejected; scaling to ≤ 524,288 px keeps aspect; limits
  matrix (face × word lists, minors always); history round-trip with/without refs; legacy decode.
- [ ] Implement; `swift test`; commit "Add reference images to jobs".

### Task R2: engine — reference call and Improve

**Files:** `Sources/ImagenEngineMLX/{PackagePipeline,PipelineHost,MLXImageEngine,PipelineDriving}.swift`, tests
(fake pipeline + opt-in GPU tests).

**Interfaces:** `ImageEngine.improve(prompt:style:onToken:) async throws -> String`; `PipelineDriving.improve(...)`.

- [ ] Tests first (fake): references passed in order with `maxReferencePixels`; improve runs under the gate (a run
  and an improve never overlap), cancel via onToken stops and restores, unload after.
- [ ] GPU (opt-in `IMAGEN_MLX_TESTS=1`): one Create with 2 refs at 1024 q8; one Improve of "a black dog" (Photo) and
  "a black dog" (Manga / anime); check peaks against the catalog; outputs to `~/Pictures/imagen-m1-check/post-m1/`.
- [ ] Commit "Run references and Improve prompt in the engine".

### Task R3: UI — Add images, ✨ Improve, history

**Files:** `Sources/Imagen/Views/{PromptBar,StudioView,HistoryStrip}.swift`, new `ReferenceStrip.swift`,
`Sources/ImagenCore/App/StudioState*.swift`, README, CHANGELOG, CLAUDE.md, screenshots.

- [ ] Tests first (StudioState): add/remove/reorder refs (max 3); drop of non-images ignored; Improve streams into
  the prompt, cancel restores, ⌘Z restores; refusal message shown; history "Use again" restores refs and prompt;
  feature availability (Settings → Models) disables Improve with its reason.
- [ ] Views; screenshots `create-references.png` (two refs, numbered) and `improve.png` (improved prompt); LOOK at each
  at 900 px wide too. README how-tos ("Use your own images", "Improve a prompt"), CHANGELOG, CLAUDE.md.
- [ ] GPU end to end through StudioState (opt-in): the woman-from-image-1 cartoon prompt with the app's real Cartoon
  preset and Manga / anime preset — check no speech bubbles; LOOK and report.
- [ ] Commit "Add reference images and Improve prompt to the studio".
