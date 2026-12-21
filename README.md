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

<table>
  <tr>
    <td><img src="docs/screenshots/create.png" alt="The Create screen" width="400"><br>Create: pick a profile and a size, then describe the image</td>
    <td><img src="docs/screenshots/edit.png" alt="The Edit screen with a photo open" width="400"><br>Edit: brush over a part to replace or remove it, or describe a change</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/settings.png" alt="The Settings window" width="400"><br>Settings: folders, theme, models on disk and this Mac's memory tier</td>
    <td><img src="docs/screenshots/about.png" alt="The About window" width="300"><br>About: the version and the licences of the app and its models</td>
  </tr>
</table>

## Installation

### Download

imagen comes as a signed, notarized DMG for macOS 15 or later on Apple Silicon (on GitHub Releases from the
first public release):

1. Download `imagen-<version>.dmg` and open it.
2. Drag **imagen** onto **Applications**.
3. Open imagen from Applications. It sets up its models itself the first time you make an image.

Once installed, imagen is listed under **Open With** for images in Finder.

### Build from source

```sh
swift run           # opens the app window (or: claude-update)
swift build
```

`swift build` also compiles MLX's GPU shaders (the `mlx-swift_Cmlx.bundle` next to the executable); `xcodebuild`
is not needed. The first build takes a few minutes. Images are generated on this Mac with FLUX.2 Klein 4B through
[flux-2-swift-mlx](https://github.com/VincentGourbin/flux-2-swift-mlx) 3.2.0.

### Package a release

`scripts/release.sh` builds `release/imagen.app` and `release/imagen-<version>.dmg` (the `release/` folder is
not committed). A dry run needs no credentials, and no network once the pinned Swift packages are downloaded (the
first `swift build` of a clean checkout fetches them). It signs the app ad hoc (with the hardened runtime), leaves
the DMG unsigned, and checks the result: the Info.plist, the bundled Swift libraries, `--version`, that MLX finds
its GPU shaders inside the app, and that the DMG holds `imagen.app` and an Applications link.

```sh
scripts/release.sh --dry-run
```

The signed release needs a Developer ID Application certificate in the keychain and a notarytool profile, created
once with `xcrun notarytool store-credentials <profile>`. Neither is stored in the repo:

```sh
scripts/release.sh --identity "Developer ID Application: <Name> (<TEAMID>)" --notary-profile <profile>
```

It checks that the identity is in the keychain, signs the app with the hardened runtime and runs the same checks
before anything is sent to Apple, then notarizes and staples the app, and signs, notarizes and staples the DMG.
It contacts Apple's timestamp server (`codesign --timestamp`) and the notary service.
`spctl -a -vv release/imagen.app` should then say `accepted, source=Notarized Developer ID`.
`scripts/make-icon.sh` redraws the placeholder app icon (`Resources/AppIcon.icns`).

## Configuration

Settings (Command-comma):

| Setting | Default | What it does |
|---|---|---|
| Output folder | `~/Pictures/imagen` | where finished images are saved (the next image uses a new folder) |
| Models folder | `~/Library/Application Support/imagen/Models` | where downloaded models are kept. Models already in a newly chosen folder are used; nothing is moved. Can't change while an image is being made |
| Appearance | Dark | the dark or light theme, switched at once |
| Models on disk | | the downloaded models with their sizes (and how much deleting frees when parts are shared); Delete removes one after asking (parts another model uses stay). Not while an image is being made or a cancelled one is still stopping |
| This Mac | | "Mac memory: 64 GB (Extra large tier)": the memory tier decides the model and image sizes |
| Work as a smaller Mac | Off | hidden: shows when Option is held as Settings opens, or while it is on. Uses a lower tier's model and sizes, for testing |

A chosen folder must be a folder imagen can write to; otherwise the setting stays as it was and Settings says why.
`IMAGEN_MODELS_ROOT` (an environment variable, for testing and development) names the models folder and wins over the
setting.

`imagen --version` (or `swift run Imagen --version`) prints the version and quits.

## How to

**Create an image.** Choose Create, a profile and a size (the caption under the size buttons shows the pixel size on
this Mac), describe the image and press Create (Command-Return).

**Open an image to edit.** Press Command-O, drop an image on the canvas, choose "Edit this" on a finished image (or
in a history thumbnail's context menu), use Finder's "Open With", or start the app with a path:
`swift run Imagen ~/Pictures/photo.jpg`. Images up to 100 megapixels and 300 MB open.

**Replace or remove something.** In Edit, choose Replace or Remove and brush over the part to change. Brush keys:
`[` and `]` make the brush smaller and larger (typed as your keyboard types them, e.g. ⌥8 and ⌥9 on a Swedish one), `E` switches between brush and eraser, Command-Z undoes the last
stroke (while you type in a text field, the keys type and ⌘Z undoes typing; brushing on the image brings them back). For Replace, describe what goes there. For Remove, you can
name what you are removing ("bench"), which often removes it more cleanly; leave it empty to fill the area with
background. Press Replace or Remove (Command-Return). Only the brushed area changes, and the result keeps the photo's
full size.

**Edit by instruction.** Choose Instruct and describe the change ("make it night"); no brush is needed. The whole
image is changed at the size the note under the text says (about 1 to 2.4 megapixels, depending on the Mac's memory).

**Manage models.** Open Settings (Command-comma). Models on disk lists each downloaded model with its size; Delete
removes it after asking. It downloads again, after asking, the next time it's needed.

**See the version and licences.** Choose imagen > About imagen: the version, that images are for non-commercial use,
and the licence of imagen (MIT) and of each installed model, with a link to it.

**After an edit.** "Keep editing this" makes the result the image to edit, with a fresh mask; "Back to the
original" returns to the image and mask you started from. Every result is saved in `~/Pictures/imagen`.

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
`StudioGPUTests.testEditsAPhotoThroughTheStudio` runs Replace, Remove (with and without a name) and Edit by
instruction through the Edit screen's state; it needs `IMAGEN_CHECK_SOURCE` and takes `IMAGEN_CHECK_MASK` and
`IMAGEN_CHECK_OUTPUT` the same way.

## License

MIT. See [LICENSE](LICENSE).
