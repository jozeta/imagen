# imagen

A simple, local AI image generator and editor for Apple Silicon Macs. Pick what kind of image you
want (photo, cartoon, manga, art or text), type a prompt, and get an image. Or open a picture and
change it, by brushing over a part and describing what goes there, or by typing an instruction.

imagen sets itself up. It picks the right model for what you're making, sizes it to your Mac's
memory, and downloads it. There are no model files, samplers or settings to learn. Everything runs on
your Mac, with no account and no cloud.

**Version:** 0.1.0 · **Status:** early development, nothing usable yet. Started 2026-12-21.
Design: [docs/superpowers/specs/2026-12-21-imagen-design.md](docs/superpowers/specs/2026-12-21-imagen-design.md).

## Who it's for

Mac users with Apple Silicon who want local AI images without learning the tooling behind them.

## Features (planned)

**Milestone 1**

- **Create:** text to image with five profiles: Photo, Cartoon, Manga/Anime, Art, Text.
- **Replace:** brush over part of an image and type what should be there instead.
- **Remove:** brush over an object and it's erased, with the background filled in.
- **Edit by instruction:** "make it night", "turn it into a watercolour", with no brush needed.
- **Automatic setup:** detects your Mac's memory, chooses and downloads the right model, and shows
  its size and licence first.
- Edits keep your photo's full resolution. History, settings, and an About page with the version.

**Milestone 2:** extend the canvas past the image edges, upscale, click an object to select it, and
the Qwen-Image models for better text in images and instruction edits.

**Later:** a dedicated anime/manga model, more profiles.

## Requirements

- A Mac with Apple Silicon (M1 or newer) and **16 GB of memory or more**. 8 GB Macs aren't supported.
  16 GB Macs are supported but not yet tested on real hardware, and work at up to 768×768.
- macOS 15 or newer. Building from source needs Xcode 16 or newer (Swift 6.0 or newer).
- Disk space for models: about 8–12 GB, depending on your Mac's memory tier.

| Your Mac's memory | What imagen uses |
|---|---|
| 16 GB | FLUX.2 Klein 4B at 4-bit, images and edits up to 768×768 |
| 24–32 GB | FLUX.2 Klein 4B at 8-bit, up to 1024×1024 |
| 48–63 GB | FLUX.2 Klein 4B at full precision, images up to 1536×1536, edits up to 1024×1024 |
| 64 GB or more | FLUX.2 Klein 4B at full precision, images up to 2048×2048, edits up to 1536×1536 |

Images with lettering (the Text profile) are made at up to 1024×1024 on every Mac, because larger sizes garble
the letters.

Edits by brush (Replace, Remove) are blended back into your photo at its full resolution.

## Licence of the images

The imagen code is MIT-licensed. Each model has its own licence, which imagen shows before downloading
it. imagen is meant for **non-commercial use** of the images you make.

## Privacy

Nothing leaves your Mac. The only network traffic is downloading models from Hugging Face, from
pinned versions whose checksums are verified. No telemetry, no account.

## What's new

### 0.1.0

- Project created. Older versions are listed in [CHANGELOG.md](CHANGELOG.md).

## Screenshots

<!-- Once the UI exists, show the screenshots in a grid with a caption under each (claude-shots
     --write imagen refreshes the images), e.g.:
<table>
  <tr>
    <td><img src="docs/main.png" alt="Main screen" width="400"><br>The main screen</td>
    <td><img src="docs/settings.png" alt="Settings" width="400"><br>Settings</td>
  </tr>
</table>
-->

## Installation

Signed and notarized downloads will be on GitHub Releases from the first public release. Until then,
build from source:

```sh
swift run           # opens the app window (or: claude-update)
swift build
```

`swift build` also compiles MLX's GPU shaders (the `mlx-swift_Cmlx.bundle` next to the executable); `xcodebuild`
is not needed. The first build takes a few minutes. Images are generated on this Mac with FLUX.2 Klein 4B through
[flux-2-swift-mlx](https://github.com/VincentGourbin/flux-2-swift-mlx) 3.2.0.

## Configuration

Planned settings (none exist yet):

| Setting | Default | What it does |
|---|---|---|
| Output folder | `~/Pictures/imagen` | where finished images are saved |
| Model folder | `~/Library/Application Support/imagen/Models` | where downloaded models are kept |
| Appearance | Dark | dark or light theme |
| Models on disk | | lists downloaded models with their sizes, and deletes them |

## How to

(A short how-to for each main task, once the app does something.)

## Tests

```sh
swift test
swiftlint           # if installed (brew install swiftlint)
```

The GPU tests run the real model and are skipped unless asked for. They need the models installed (by the app,
in `~/Library/Application Support/imagen/Models`, or in the folder `IMAGEN_MODELS_ROOT` names):

```sh
IMAGEN_MLX_TESTS=1 swift test --filter MLXSmokeTests
```

`MLXSmokeTests.testReplaceAndRemoveThroughJobRunner` also needs `IMAGEN_CHECK_SOURCE` (a photo),
`IMAGEN_CHECK_MASK` (`x,y,width,height` of an object in it) and `IMAGEN_CHECK_OUTPUT` (a folder for the results).

## License

MIT. See [LICENSE](LICENSE).
