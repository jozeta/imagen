# Adult Mode on Z-Image Turbo Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An opt-in Adult content switch that adds three Adult styles, made from text only by Z-Image Turbo as a
second image engine, while every other style stays on FLUX.2 Klein unchanged.

**Architecture:** The Z-Image core is vendored as a local SwiftPM package (`Vendor/ZImage`, platform lowered to
macOS 15). A new target `ImagenEngineZImage` wraps it as an `ImageEngine`; `RoutingImageEngine` sends each request to
the FLUX or Z-Image engine by `variant.engine`, so `JobRunner` keeps one engine. The catalog gains engine `zimage` and
one variant `zimage-turbo` flagged `adult`; `ModelSelector` uses it for Adult styles only.

**Tech Stack:** Swift 6 tools / Swift 5 mode, SwiftPM, mlx-swift 0.33.0, SwiftUI, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-22-adult-mode-design.md` (with its "Builder check answers"); spike:
`docs/superpowers/specs/2026-12-22-z-image-spike.md`. Owner decision 2026-12-22: no check of the finished image; the
prompt hard limits stay.

## Global Constraints

- macOS 15+ stays the app's minimum; `flux-2-swift-mlx` stays pinned `exact: "3.2.0"`.
- Vendored upstream: `xocialize/z-image-swift` @ `f7c22ed92ac4e35dab0f9c110812f2dfa981150f`, `Sources/ZImage` only,
  unchanged; helpers `xocialize/mlx-exact-conv-swift` @ `26096a792c0c32eda48eb97bc4dadd56dc5c7cc0` (Apache-2.0) and
  `xocialize/mlx-profiling` @ `a1cee71340e28253b1796c655ac861756c87452d` (MIT), pinned by revision.
- Weights: `mlx-community/Z-Image-Turbo-bf16` @ `0855b22d6384adae91cc365621c7c8f12c602070`, Apache-2.0, ungated.
- One variant `zimage-turbo`: DiT quantized to int4 at load; 8 steps; guidance 0; the job's seed; no negative prompt.
- Stored raw values never change: `StyleGroup.adult`, `Style.adultPhoto`, `.adultPainting`, `.adultIllustration`,
  `ModelEngine.zImage = "zimage"`, `AppSettings` key `adultContent`.
- Copy (exact): switch "Adult content"; confirmation "I am 18 or older, and I'll use this only for fictional
  adults." with buttons "Cancel" / "Turn On"; greyed reason "Adult styles make images from text only."; Use again
  note "Adult styles are off in Settings."; Models feature "Adult styles".
- Every Adult preset contains "adults over 25" and names no artist, studio, brand or person.
- Hard limits unchanged and always on (`ContentLimits`); jobs never download; the memory guard decides every load;
  SHA-256 verified before loading; Z-Image component folders allowlisted like FLUX's.
- Lint: `swiftlint lint --strict Sources Tests` clean (file 400, type body 250, complexity 10). TDD throughout.

## Review Focus

1. Switch turned off while an Adult style is chosen → the style falls back to `Style.defaultStyle` at once and no
   adult job can start (Task 6 test).
2. References added, then an Adult style chosen → references stay listed, greyed, and are not sent; the request has
   no image input (Task 6 test; Task 5 JobRunner refusal test).
3. Switch turned off during a Z-Image download or while Z-Image is held in memory → download cancelled, memory freed
   (Task 6 test).
4. An adult prompt with a minor term or an age under 18 with any Adult style → refused before anything loads
   (Task 4 test).
5. "Use again" on an adult history item with the switch off → prompt restored, default style, the note shown
   (Task 6 test).

---

### Task 1: Vendored Z-Image package and engine target that build

**Files:**
- Create: `Vendor/ZImage/Package.swift`, `Vendor/ZImage/Sources/ZImage/**` (copied), `Vendor/ZImage/LICENSE`,
  `Vendor/ZImage/README.md` (origin, revision, the one change)
- Create: `Sources/ImagenEngineZImage/ZImageVersion.swift` (a placeholder type so the target compiles)
- Modify: `Package.swift` (local dependency `.package(path: "Vendor/ZImage")`, target `ImagenEngineZImage`
  depending on `ZImage` and `ImagenCore`; `Imagen` depends on it; test target `ImagenEngineZImageTests`)
- Modify: `.swiftlint.yml` (exclude `Vendor/`)

**Interfaces:** Produces: library product `ZImage` (upstream public API: `ZImageWeights.loadTransformer/loadVAE/
loadTextEncoder/quantizeDiT`, `ZImageTextEncoder`, `ZImageGenerator.generate(prompt:negativePrompt:width:height:
steps:guidanceScale:seed:onStep:)`).

- [ ] Step 1: copy `Sources/ZImage` and `LICENSE` from the pinned revision; `Vendor/ZImage/Package.swift` with
  `platforms: [.macOS(.v15)]`, one library `ZImage`, dependencies mlx-swift, mlx-swift-lm, swift-transformers (only
  `Tokenizers`; drop `Hub` if nothing imports it), the two helpers by revision. No tests, CLI or wrapper copied.
- [ ] Step 2: `swift build` from the repo root. Expected: Build complete; `Package.resolved` keeps mlx-swift 0.33.0,
  mlx-swift-lm 3.33.0, swift-transformers 1.4.0, flux-2-swift-mlx 3.2.0.
- [ ] Step 3: `swift test` (all existing tests pass) and lint clean.
- [ ] Step 4: commit "Vendor the Z-Image core for a second engine".

### Task 2: Catalog engine `zimage` and the `zimage-turbo` variant

**Files:**
- Modify: `Sources/ImagenCore/Catalog/ModelCatalog.swift` (engine case, roles, quantizations, `adult` flag, validation)
- Modify: `Sources/ImagenCore/Resources/catalog.json` (component `zimage-turbo-bf16`, variant `zimage-turbo`)
- Modify: `Sources/ImagenCore/Selection/ModelSelector.swift` only if needed for `ImageTask.engine`
- Test: `Tests/ImagenCoreTests/ZImageCatalogTests.swift`

**Interfaces:** Produces: `ModelEngine.zImage` (raw `"zimage"`, `isCoreML == false`, quantizations `[.q4]`, roles
`[.transformer, .vae, .textEncoder]`); `ModelVariant.adult: Bool?` (catalog key `adult`) and
`ModelVariant.isAdult: Bool { adult ?? false }`; `ModelCatalog` rejects (`wrongEngine`) a `zimage` variant whose tasks
aren't exactly `[create]` or that isn't `adult`, and an `adult` variant of any other engine.

- [ ] Step 1: failing tests: `testZImageTurboIsAnAdultCreateOnlyVariant` (engine `.zImage`, tasks `[.create]`,
  `isAdult`, `defaultSteps == 8`, licence `Apache-2.0`, not `needsAccount`); `testEveryZImageFileIsPinned` (repo
  `mlx-community/Z-Image-Turbo-bf16`, revision above, every file has size + 64-hex sha256, the 19 files of the spike
  including tokenizer and scheduler files, installPath unique); `testCatalogRefusesAZImageVariantThatEdits`,
  `testCatalogRefusesAnAdultFluxVariant`.
- [ ] Step 2: run `swift test --filter ZImageCatalogTests`; expected FAIL.
- [ ] Step 3: implement. SHA-256: from the Hugging Face tree API's `lfs.oid` for LFS files, `shasum -a 256` of the
  spike download for the rest (`/private/tmp/claude-501/s/417681421599/scratchpad/zimage/weights/Z-Image-Turbo`,
  re-download if gone); check both agree for LFS files. Peaks: leave a single conservative `create` peak per side
  marked `provisionalPeaks: true` until Task 7 replaces them (sides 768/1024/1536: 20, 26, 40 GiB).
- [ ] Step 4: tests pass; full suite and lint clean; commit "Add Z-Image Turbo to the catalog".

### Task 3: Adult styles and presets

**Files:**
- Modify: `Sources/ImagenCore/Profiles/Profile.swift`, `Sources/ImagenCore/Profiles/ProfilePreset.swift`
- Test: `Tests/ImagenCoreTests/AdultStylesTests.swift`

**Interfaces:** Produces: `StyleGroup.adult` (display "Adult", last in the menu); `Style.adultPhoto` ("Photo",
family `.photo`), `.adultPainting` ("Painting", `.art`), `.adultIllustration` ("Illustration", `.art`);
`Style.isAdult: Bool`; `StyleGroup.menuGroups(adultContent: Bool) -> [StyleGroup]` (all but `.adult` when false).

- [ ] Step 1: failing tests: `testAdultSectionHoldsThreeStyles`; `testEveryAdultPresetSaysAdultsOver25`
  (`ProfilePreset.style(for:)` contains "adults over 25"); `testAdultSectionIsHiddenWhenOff`; the existing
  "presets never name artists…" test covers the new presets (run it).
- [ ] Step 2: FAIL; Step 3: implement (presets: photo = "photograph of adults over 25, natural light, sharp detail,
  tasteful nude or erotic art"; painting = "oil painting of adults over 25, fine art nude, painterly brushwork";
  illustration = "illustration of adults over 25, clean line art, soft colours, mature figures" — wording may be
  tuned, the "adults over 25" phrase may not).
- [ ] Step 4: pass, full suite, lint; commit "Add the Adult style section".

### Task 4: Selection, availability and limits for Adult styles

**Files:**
- Modify: `Sources/ImagenCore/Selection/ModelSelector.swift` (adult branch), `FeatureAvailability.swift`
  (`AppFeature.adult`), `Sources/ImagenCore/Catalog/ModelTable.swift` (row only when shown)
- Test: `Tests/ImagenCoreTests/AdultSelectionTests.swift`

**Interfaces:** Produces: `ModelSelector.select(style:task:...)` for an adult style and task `.create`: candidates are
the catalog's `isAdult` variants (installed ones when given), `maxSide` 768/1024/1024/1536 by tier
(`WorkSizes.maxSide` for `.create` with an adult style), any other task → `SelectionError.featureUnavailable`;
non-adult styles never get an adult variant (ladder, larger and `otherEngine` paths all exclude `isAdult`).
`AppFeature.adult` (display "Adult styles", task `.create`, availability judged with `.adultPhoto`).
`ModelTable.rows(..., adultContent: Bool)`: adult variants listed only when true, feature text "Adult styles".

- [ ] Step 1: failing tests: `testAdultStyleUsesZImageOnly` (installed both Klein and Z-Image → Z-Image);
  `testOrdinaryStyleNeverUsesZImage` (only Z-Image installed → `notInstalled(.create)` for `.standard`);
  `testAdultStyleRefusesEveryEditTask`; `testAdultSidesByTier`; `testAdultFeatureGreysOutWithoutZImage`
  (`.noModel(recommended: zimage-turbo)`); `testModelsTableHidesZImageWhenOff`;
  `testAdultPromptWithMinorTermIsRefused` (through `JobRunner` with a fake engine: "nude, loli" and "nude 16 year
  old" with each adult style → refused before the engine is called).
- [ ] Step 2: FAIL; Step 3: implement; Step 4: pass, full suite, lint; commit "Pick Z-Image for Adult styles only".

### Task 5: The Z-Image engine and routing

**Files:**
- Create: `Sources/ImagenEngineZImage/ZImageEngine.swift`, `ZImageHost.swift`, `ZImageDriving.swift` (protocol over
  the vendored generator so tests use a fake), `ZImagePackageDriver.swift` (the only file that calls `ZImage`)
- Create: `Sources/ImagenCore/Engine/RoutingImageEngine.swift`
- Modify: `Sources/ImagenCore/Engine/JobRunner.swift` (refuse an adult variant with image input)
- Test: `Tests/ImagenEngineZImageTests/ZImageHostTests.swift`, `Tests/ImagenCoreTests/RoutingImageEngineTests.swift`

**Interfaces:**
- Consumes: Task 2's `ModelEngine.zImage`; the `ImageEngine` protocol (`run`, `improve`, `releaseMemory`,
  `heldModel`); `ModelStore.directory(for:)`; Task 1's `ZImage`.
- Produces: `public final class ZImageEngine: ImageEngine` (`init(store:)` as `MLXImageEngine`; `improve` throws
  `ZImageEngineError.unsupported`; `run` accepts only `.create`-type input with no images, else
  `ZImageEngineError.unsupported`); `protocol ZImageDriving: Sendable { func load(components: ZImageFolders) async
  throws; func generate(prompt: String, width: Int, height: Int, steps: Int, seed: UInt64, onStep: @Sendable (Int,
  Int) -> Void) async throws -> CGImage; func unload() async }`; `public struct RoutingImageEngine: ImageEngine`
  (`init(flux: ImageEngine, zImage: ImageEngine)`; routes by `request.variant.engine`; `improve` → flux;
  `releaseMemory` frees both; `heldModel` returns whichever is non-nil, flux first).
- Host rules (as `PipelineHost`): one run at a time; verify every catalog file is installed before loading; refuse any
  entry in the component folders but catalog files and imagen's markers (reuse `PipelineHost.unexpectedEntry`'s rules:
  move the shared check to ImagenCore if it isn't there, without changing its behaviour); keep the model loaded
  between runs; `heldModel()` reports bytes of the loaded model; cancel checked between steps, unload on cancel;
  int4 quantization at load; 8 steps, guidance 0, no negative prompt.

- [ ] Step 1: failing tests (fake driver): `testRunsCreateWithEightStepsAndTheSeed`; `testRefusesImageInput`;
  `testRefusesAFolderWithAnUnexpectedFile`; `testKeepsTheModelBetweenRunsAndReportsIt`;
  `testReleaseMemoryUnloads`; `testCancelBetweenStepsUnloads`; `testRoutesByEngine`; `testImproveGoesToFlux`;
  JobRunner `testAdultVariantWithAReferenceIsRefused`.
- [ ] Step 2: FAIL; Step 3: implement; `ZImagePackageDriver` mirrors the upstream wrapper's load (bf16 DiT →
  `quantizeDiT(bits: 4)`, VAE fp32, encoder bf16, tokenizer from the `tokenizer` folder, scheduler shift from
  `scheduler/scheduler_config.json`) and converts RGB8 pixels to `CGImage`; `MLX.Memory.clearCache()` on unload.
- [ ] Step 4: pass, full suite, lint; commit "Add the Z-Image engine behind a routing engine".

### Task 6: Settings switch, studio and app wiring

**Files:**
- Modify: `Sources/ImagenCore/App/AppSettings.swift` (`adultContent`), `AppServices.swift` (+ extensions: routing
  engine; model table and availability with `adultContent`; on switch-off cancel Z-Image downloads and
  `releaseMemory` when Z-Image is held), `StudioState+Styles.swift` (fallback; greyed reasons), `StudioState+Text.swift`
  (copy), `StudioState+References.swift` / `+Improve` (blocked with an adult style), "Use again" in
  `StudioState+History.swift` or where it lives
- Modify views: `SettingsView` General (toggle + confirmation sheet), the Style menu (sections from
  `StyleGroup.menuGroups(adultContent:)`), edit toolbar style list (never `.adult`), `ReferenceStrip`/`PromptBar`
  (greyed with the reason)
- Test: `Tests/ImagenCoreTests/StudioStateAdultTests.swift`, `Tests/ImagenCoreTests/AppSettingsTests.swift`

**Interfaces:** Consumes Tasks 3–5. Produces: `AppSettings.adultContent: Bool` (default false);
`StudioState.adultContent: Bool` (set by `AppServices`); `StudioState.adultBlockReason: String?` (the exact copy when
an adult style is chosen, else nil); `StudioState.adultStylesOffNote` = "Adult styles are off in Settings.".

- [ ] Step 1: failing tests: `testAdultContentDefaultsOff`; `testTurningOffFallsBackToTheDefaultStyle`;
  `testReferencesAreNotSentWithAnAdultStyle`; `testImproveIsBlockedWithAnAdultStyle`;
  `testUseAgainOfAnAdultItemWhenOffUsesTheDefaultStyleAndSaysSo`; `testTurningOffCancelsZImageDownloadAndFreesIt`
  (AppServices with fakes); `testEditToolbarStylesLeaveOutAdult`.
- [ ] Step 2: FAIL; Step 3: implement (the confirmation is required only when turning on); Step 4: pass, full suite,
  lint; run the app by hand once: switch on → section appears; off → gone.
- [ ] Step 5: commit "Add the Adult content switch".

### Task 7: Measured peaks

**Files:**
- Create: `scripts/measure-zimage-peaks.sh`, `Tests/ImagenEngineZImageTests/ZImageGPUTests.swift`
  (opt-in `IMAGEN_MLX_TESTS=1`, skips unless installed; one run per process at `IMAGEN_PEAK_SIDE`)
- Modify: `Sources/ImagenCore/Resources/catalog.json` (measured peaks, drop `provisionalPeaks`)
- Test: `Tests/ImagenCoreTests/ZImageCatalogTests.swift` (`testZImageRecommendedTier`)

- [ ] Step 1: GPU test generates one 768² image with an ordinary prompt through `ZImageEngine` from a models folder
  that hard-links the spike's files (never the owner's models folder unless Z-Image is installed there by the owner).
- [ ] Step 2: script runs sides 768/1024/1536, two processes each, records the higher process peak + the runs'
  difference, prints the catalog `peaks` JSON (as `measure-9b-peaks.sh`).
- [ ] Step 3: paste peaks; `testZImageRecommendedTier` asserts `WorkSizes.recommendedTier(for:)` matches what the
  peaks give (expected `.medium` or `.large`; assert the computed one and record it in the spec).
- [ ] Step 4: full suite, lint; commit "Measure Z-Image's memory peaks".

### Task 8: Docs

**Files:** `README.md` (Adult content how-to, settings table row, Models list, What's new), `CHANGELOG.md`
(Unreleased), `CLAUDE.md` (engine, catalog, styles, setting, layout), `SECURITY.md` (threat model: adult mode,
no image input, hard limits), About credits (Z-Image Apache-2.0, z-image-swift MIT, helpers' licences),
`docs/superpowers/specs/2026-12-22-adult-mode-design.md` (status line).

- [ ] Step 1: write; Step 2: full suite (`testVersionMatchesRepoFile` etc.), lint; commit "Document adult mode".
