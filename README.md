# imagen

A simple, local AI image generator and editor for Apple Silicon Macs. Pick what kind of image you
want from one Style menu (photos, painting, cartoon and anime, comics, 3D and game art, or lettering), type a prompt,
and get an image. Or open a picture and
change it, by brushing over a part and describing what goes there, by typing an instruction, by extending it to a
wider, taller or square picture, or by upscaling it to two or four times its size.

imagen sets itself up. It recommends the right model for your Mac's memory, downloads it with one click, and picks
the model and image size for every image itself. There are no model files, samplers or settings to learn. Everything runs on
your Mac, with no cloud and no account needed (a Hugging Face account is optional, only for models marked "Needs
account").

**Version:** 0.1.0 (2026-12-23) · **Status:** the first public release; download it from
[GitHub Releases](https://github.com/jozeta/imagen/releases).
Design: [docs/superpowers/specs/2026-12-21-imagen-design.md](docs/superpowers/specs/2026-12-21-imagen-design.md).

## Who it's for

Mac users with Apple Silicon who want local AI images without learning the tooling behind them: no Python, no
model files, no sampler settings, no account needed.

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/create-result.png" alt="Generate Image showing a photo of a lighthouse at dusk made from the description “a lighthouse at dusk”"><br>Generate Image: pick a size, describe the image, choose a style and press Create (made at the Large tier: 1536 × 1536)</td>
    <td width="50%"><img src="docs/screenshots/edit.png" alt="The Edit screen with a photo of a park bench, the bench brushed over and “a small wooden boat” typed in"><br>Edit: brush over a part and describe what goes there (Replace), or erase it (Remove)</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/no-models.png" alt="Generate Image with no model yet: a banner says “Generate Image needs an image model. Download FLUX.2 Klein 4B (bf16), 12.2 GB, recommended for this Mac, to turn it on.” with Download and Open Settings buttons, and the Style menu and Create button greyed out"><br>Without a model, its features are greyed out and a banner says why, with Download and Open Settings</td>
    <td width="50%"><img src="docs/screenshots/create.png" alt="The empty Generate Image screen: Generate Image and Edit in the sidebar, three sizes, and the Style menu between the description and the Create button"><br>Generate Image and Edit in the sidebar, three sizes, and the Style menu between the description and Create; the caption under the sizes gives the pixel size on this Mac</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/settings-models.png" alt="Settings, Models tab: “This Mac: 64 GB · Extra large” with the Tier menu, then a table of models, starting with the FLUX.2 Klein 4B models and 9B, each with its star ranking, what it is used for, its features, size, recommended memory and a Download button; the 4B bf16 model is marked Recommended for this Mac, and 9B says to sign in to Hugging Face"><br>Settings → Models: this Mac's memory and tier, and every model with its ranking, features, size, recommended memory and Download or Remove</td>
    <td width="50%"><img src="docs/screenshots/settings.png" alt="Settings, General tab: the output and models folders with Choose buttons, the Dark or Light theme, and the Hugging Face account section"><br>Settings → General: where images and models are kept, the theme, and the optional Hugging Face account</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/create-references.png" alt="Generate Image with two reference images over the prompt, numbered 1 (a man's portrait) and 2 (a red armchair), the caption “Refer to them in your prompt, e.g. the person in image 1 as a manga character.” and the description “the man from image 1 sitting in the armchair from image 2”"><br>Use your own images: up to three numbered references over the prompt; refer to them as image 1, image 2…</td>
    <td width="50%"><img src="docs/screenshots/improve.png" alt="Generate Image after Improve prompt: “a poster that says "Open late"” rewritten for the Poster style into a fuller description that keeps “Open late” in quotes, with “Back to your text (⌘Z)” above it and the sparkles button at the right end of the text field"><br>✨ Improve prompt rewrites a short description for the chosen style; ⌘Z puts your own text back</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/extend.png" alt="The Edit screen with Extend chosen: a square photo of a park bench inside a dashed 16:9 outline whose new strips are hatched, the layout buttons Wider 16:9 (chosen), Taller 9:16, Square (greyed out) and Zoom out, the note “Will be made at 1024 × 576, then scaled to your image.” and the Extend button"><br>Extend: choose a layout; the new area is drawn around your image.</td>
    <td width="50%"><img src="docs/screenshots/about.png" alt="The About window: version 0.1.0 and the licences of imagen and its models"><br>About: the version and the licences of the app and its models</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/styles.png" alt="The Style menu open, listing all its sections and styles, from Photo (Standard, Portrait, …) to Text (Text, Clean typography, Neon sign, … Poster), with Poster chosen"><br>The Style menu: 38 styles in seven sections, from Photo to Text (here with Poster chosen)</td>
    <td width="50%"><img src="docs/screenshots/edit-empty.png" alt="Edit with no image open: “Open an image to edit it”, a drop hint and an Open an image button"><br>Edit with no image yet: open one with the button, Command-O or by dropping it on the canvas</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/upscale.png" alt="The Edit screen with Upscale chosen: a photo of a lighthouse at dusk, the factor buttons ×2 (chosen) and ×4, the note “Will be 3072 × 3072.” and the Upscale button, with no text field"><br>Upscale: make an image two or four times larger, on the Neural Engine.</td>
    <td width="50%"><img src="docs/screenshots/select.png" alt="The Edit screen with Replace and the Select tool chosen: a photo of a lighthouse at dusk with the tower outlined by a light tint after one click, and the Tool picker (Brush, Select), Select subject, Next outline, Undo and Clear"><br>Click to select: one click outlines the lighthouse as the mask.</td>
  </tr>
</table>

## Features

- **Generate Image:** text to image with one Style menu of 38 looks in sections, from cinematic photos to
  watercolour, comics, pixel art and neon-sign lettering (see [Styles](#styles)). Square, landscape or portrait.
- **Your own images:** add up to three reference images ("the woman from image 1 as a manga character", "the man
  from image 1 in the armchair from image 2"); the style still applies.
- **✨ Improve prompt:** rewrites a short description into a fuller one for the chosen style, on your Mac, with the
  model you already have.
- **Replace:** brush over part of an image and type what should be there instead; the new object stays inside the
  brushed area and is matched to the photo's colour.
- **Remove:** brush over an object and it's erased, with the background filled in. Nothing to type: imagen works out
  what you brushed, on your Mac. With the optional LaMa model (217 MB) installed, it takes a fraction of a second.
- **Zoom:** pinch or Command-scroll to zoom the image in and out, two-finger scroll to pan; Command-plus, Command-minus
  and Command-0 too.
- **Click to select:** in Replace and Remove, click an object and its outline becomes the mask (SAM 2.1 on the
  Neural Engine); Shift-click adds, Option-click takes away, and the brush still touches up the edges.
- **Edit by instruction:** "make it night", "turn it into a watercolour", with no brush needed.
- **Extend:** grow an image to 16:9, 9:16, a square, or zoom out on every side; the new area is drawn to match and
  toned to meet the photo at the seam, and the original pixels stay as they were.
- **Upscale:** make an image two or four times larger with Real-ESRGAN, which adds detail instead of just
  stretching pixels; it runs on the Mac's Neural Engine and needs no text.
- **Full resolution:** Replace and Remove change only the brushed or selected area and blend it back into your photo at its
  full size; a 24-megapixel photo stays 24 megapixels.
- **Simple model setup:** Settings → Models lists every model with what it does, its size and the memory it's
  meant for, grouped by what it's used for (smallest memory first), ranks each against the others that do the same job
  (★ Good, ★★ Better, ★★★ Best) and marks the one recommended for your Mac; with several of a kind installed, imagen
  uses the best one that fits your Mac; Download and Remove are one click. A feature without a
  model is greyed out, with a message saying which model turns it on. For each image, imagen picks the model and
  image size itself.
- **Memory guard:** checks free memory before every job. If the usual size won't fit, it first unloads the model
  kept from the previous image when that could help (when the job needs another model, or freeing it allows a larger
  size or a better model), then uses a smaller size or, after that, a smaller model (and says so), or stops with a
  message, instead of slowing your Mac to a crawl.
- **Uncensored content (optional, off):** for adults making art of fictional adults. Turned on in Settings → General after
  confirming you are 18 or older, it adds three Uncensored styles that make images from a description only, with their
  own model, Z-Image Turbo. The content limits stay on (see [Uncensored content](#uncensored-content)).
- **History** of the images you made, **Settings** (General and Models), and an **About** window with the version
  and licences.
- Dark (default) or light theme, keyboard shortcuts for everything, VoiceOver labels.

## Requirements

- A Mac with Apple Silicon (M1 or newer) and **16 GB of memory or more**. 8 GB Macs aren't supported.
  16 GB Macs are supported but not yet tested on real hardware.
- macOS 15 or newer. Building from source needs Xcode 16 or newer (Swift 6.0 or newer).
- Disk space for the model: 8.3 to 12.2 GB, depending on your Mac's memory (see the table), plus 1 GB free while
  it downloads (27.0 GB for the optional FLUX.2 Klein 9B). Upscale's model is another 31 MB (about 100 MB once
  unpacked and prepared).

imagen uses FLUX.2 Klein 4B (Apache-2.0) from Black Forest Labs in one of three variants. Settings → Models
recommends the one for your Mac's memory (any of them can be downloaded):

| Your Mac's memory | Tier | Model | Download | Create up to | Replace, Remove, Instruct, Extend up to |
|---|---|---|---|---|---|
| 16–23 GB | Small | FLUX.2 Klein 4B (4-bit) | 10.2 GB | 768×768 | 768×768 |
| 24–47 GB | Medium | FLUX.2 Klein 4B (8-bit) | 8.3 GB | 1024×1024 | 1024×1024 |
| 48–63 GB | Large | FLUX.2 Klein 4B (bf16) | 12.2 GB | 1536×1536 | 1024×1024 |
| 64 GB or more | Extra large | FLUX.2 Klein 4B (bf16) | 12.2 GB | 2048×2048 | 1536×1536 |

The sizes are for square images; landscape and portrait (about 19:13) have about the same number of pixels.
Images in a Text style (lettering, including Logo / icon, Sticker and Poster) are made at up
to 1024×1024 on every Mac, because larger sizes garble
the letters. Replace and Remove work on the brushed area at these sizes and blend the result into the full-size
photo. Extend works on the grown picture at these sizes (its longer side) and scales the result to the photo's own
scale. The 4-bit model downloads the full-precision weights and is made smaller when it loads.

**Optional: FLUX.2 Klein 9B.** A larger model from Black Forest Labs, under the FLUX Non-Commercial licence: a 27.0 GB
download with the Qwen3-8B text encoder (8-bit); the full-precision weights are made 8-bit when it loads. Hugging Face
gives it only to a signed-in account that accepted its terms, so it is never the recommended model and shows "Needs
account" in Settings → Models (see [How to](#how-to): use a model that needs a Hugging Face account). Its recommended
memory is 48 GB: the smallest tier whose memory holds a full-size image from it with the memory guard's headroom and
the largest run-to-run difference we measured (2.6 GB) to spare. Its measured memory use is about 21 GB at
1024 × 1024, 32 GB at 1536 and 44 GB at 2048. On a Mac with less, it shows "Needs more memory" (it can still be
downloaded, after a warning).

Once installed, it is used instead of 4B from 48 GB up, at the same image sizes as the table above, but only at the full image size: when it doesn't fit in free memory at that size, the image is made with an
installed 4B model at the full size instead, never a smaller 9B image. With only 9B installed, it is made smaller to
fit, as with any model. On smaller Macs 9B is only a last resort, after the 4B models. ✨ Improve prompt uses 9B's
text encoder only when Generate Image would use 9B at that moment, so the model that rewrites your description is
the one that makes the image. It takes longer than 4B: about 30 s for
a 1024 image, 70 s at 1536 and 2.5 minutes at 2048 on an M5 Pro; Edit by instruction at 2048 takes about 7 minutes.

Upscale uses its own small model, Real-ESRGAN x4plus (BSD-3-Clause, © 2021 Xintao Wang), converted for Core ML. It
is the same on every Mac, runs on the Neural Engine (or the CPU if the Neural Engine can't run it), and is listed in
Settings → Models with its own Download button.

**Optional: Z-Image Turbo (Uncensored styles).** Tongyi-MAI's Z-Image Turbo (Apache-2.0), a 20.5 GB download, listed in
Settings → Models only while Uncensored content is on (Settings → General). Its full-precision weights load before its
image model is made 4-bit, so its measured memory use is high: about 31 GB at 768 × 768, 43 GB at 1024 and 53 GB at
1536 (about 15 s, 30 s and 90 s per image on an M5 Pro). It is recommended from 48 GB; Uncensored styles make images at
up to 1024 × 1024 on 48–63 GB Macs and 1536 × 1536 from 64 GB, and are greyed out below 48 GB. The same download also
runs at full precision, listed as Z-Image Turbo (bf16, ★★★ Best) with no extra download: recommended from 64 GB
(measured peaks up to 53 GB; about 40 s at 1024 × 1024), used at its full size only, else the 4-bit model (★ Good)
steps in. Removing either removes both, since they are the same files; while Base or Beyond Reality (below) is installed, which use them too, Settings → Models says so instead of offering Remove.

Two more Uncensored models build on Z-Image Turbo's download and add only their own 12.3 GB image model, each recommended
from 64 GB (measured peaks up to 53 GB):

- **Beyond Reality (Z-Image)** (Apache-2.0, a photo-realism fine-tune of Turbo, ★★★ Best): used for **Uncensored photo**
  only; about 15 s, 27 s and 72 s at 768, 1024 and 1536.
- **Z-Image Base** (Tongyi-MAI, Apache-2.0, ★★ Better): the undistilled model, steered away from common flaws (blur,
  deformed hands and faces, watermarks) with a built-in negative prompt; more varied, much slower: about 1.5, 3 and 8
  minutes at 768, 1024 and 1536.

With several installed, imagen uses the best one that fits: Beyond Reality for photos, Turbo (bf16) for paintings and
illustrations, at the full size only; short of memory, Turbo (4-bit) steps in.

Click to select uses SAM 2.1 (Apache-2.0, Meta) in Apple's Core ML conversions, in three sizes, each listed in Settings →
Models with its own Download button: Tiny (80 MB, ★ Good), Base+ (166 MB, ★★ Better) and Large (457 MB, ★★★ Best,
recommended). All three suit every Mac from 16 GB (at most 0.7 GB of memory) and answer a click in about 0.2 s once
loaded; the larger ones take longer the first time (about 6 s, 17 s and 27 s to prepare once on an M5 Pro), and imagen
uses the best one installed.

## Installation

### Download

imagen comes as a signed, notarized DMG for macOS 15 or later on Apple Silicon, on
[GitHub Releases](https://github.com/jozeta/imagen/releases). The DMG and the app carry the GPL licence text, and each release's source code is the matching
version tag in this repository:

1. Download `imagen-<version>.dmg` and open it.
2. Drag **imagen** onto **Applications**.
3. Open imagen from Applications and press **Download** in the banner (or in Settings → Models) to get the model
   recommended for your Mac.

Once installed, imagen is listed under **Open With** for images in Finder.

### Build from source

```sh
git clone <this repository> imagen && cd imagen
swift run           # builds and opens the app window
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

Settings (Command-comma) has two tabs.

**General:**

| Setting | Default | What it does |
|---|---|---|
| Output folder | `~/Pictures/imagen` | where finished images are saved, as PNG (made on the first save). The next image uses a newly chosen folder |
| Models folder | `~/Library/Application Support/imagen/Models` | where downloaded models are kept. Models already in a newly chosen folder are used once they are checked ("Checking models…", which you can cancel); nothing is moved. Can't change while an image is being made, a model downloads or models are being checked |
| Theme | Dark | the dark or light theme, switched at once |
| Uncensored content | Off | adds the Uncensored section (Uncensored photo, Uncensored painting, Uncensored illustration) to the Style menu and Z-Image Turbo to Settings → Models. Turning it on asks you to confirm "I am 18 or older, and I'll use this only for fictional adults."; turning it off needs no confirmation, stops a Z-Image download and frees its memory, and switches an Uncensored style back to Photo · Standard |
| Blur Uncensored thumbnails | On | Uncensored images in the history stay blurred until you click one (unblurred until you quit) |
| Hugging Face account | Not signed in | optional, only for models marked "Needs account" in Settings → Models. Paste an access token (it starts with `hf_`) and press **Save**: imagen checks it once with Hugging Face and shows "Signed in as <name>" (or "Signed in" when it was saved before). **Remove** deletes it. The token is kept in this Mac's Keychain (the login keychain in builds without an application identifier, where macOS may ask for your keychain password after an update) and only sent to huggingface.co: to its account check when you press Save, and with downloads of models marked "Needs account" (all of such a model's files, never to the file CDN). If Hugging Face can't be reached, the token is saved anyway ("Couldn't check the token now."); one Hugging Face doesn't accept is not saved |

**Models:**

| Setting | Default | What it does |
|---|---|---|
| This Mac | | "This Mac: 64 GB · Extra large": this Mac's memory and its tier (Small 16–23 GB, Medium 24–47 GB, Large 48–63 GB, Extra large 64 GB or more), which decides the recommended model and the image sizes |
| Tier | Automatic (this Mac's tier, e.g. "Automatic (Extra large)") | the tier imagen works at: Automatic, Small (16–23 GB), Medium (24–47 GB), Large (48–63 GB) or Extra large (64 GB or more), lower or higher than this Mac's own. It sets the recommended model and the image sizes of the next image. Above this Mac's own tier, Settings warns: "This Mac may not have enough memory for this tier. imagen will make images smaller or stop if memory runs short." The memory guard still checks every image. A Mac with less than 16 GB stays unsupported whatever is chosen, and Settings shows no warning there |
| Models table | nothing installed | one row per model: its name and licence, what it's used for, the features it turns on (Generate Image, Improve prompt, Replace, Remove, Edit by instruction, Extend, Upscale for the upscaler, Click to select for SAM, or Remove for LaMa), its size (and what a download or removal really moves when parts are shared with another model), the memory it's recommended for ("Memory use estimated" under it while a model's memory use is an estimate rather than
measured), and **Download** or **Remove…**. "Recommended for this Mac" (or "Recommended for the chosen tier" when a Tier is chosen) marks the model the tier uses; "Needs more memory" marks one meant for more memory than this Mac has (it can still be downloaded, after a warning); "Needs account" marks one Hugging Face gives only to a signed-in account that accepted its terms (without a token in Settings → General, its row says "Sign in to Hugging Face in Settings → General to download this model."). A download shows its progress with **Cancel** and resumes next time. Remove asks first and keeps parts another installed model uses. An installed model that a better installed one of the same kind replaces says so under its name ("… is better and used instead. You can remove this one."); a smaller model kept beside a larger one is then only used when the larger one doesn't fit in free memory. Nothing can be downloaded or removed while an image is being made or models are being checked, and nothing removed while a model downloads |

A chosen folder must be a folder imagen can write to; otherwise the setting stays as it was and Settings says why.

Other places and switches:

- **History** is kept in `~/Library/Application Support/imagen/history.json` (the images themselves stay in the
  output folder). Copies of the reference images an image was made with are kept in
  `~/Library/Application Support/imagen/references/` and deleted when their history item goes. A history file that can't be read is moved aside as `history.corrupt-<date>.json`, never deleted.
  If the history can't be written, the image is still saved and a note under it says where.
- **`IMAGEN_MODELS_ROOT`** (an environment variable, for testing and development) names the models folder and wins
  over the setting.
- **`imagen --version`** (or `swift run Imagen --version`) prints the version and quits.
- **A path on the command line** opens that image in Edit: `swift run Imagen ~/Pictures/photo.jpg`.

### Keyboard shortcuts

| Keys | What they do |
|---|---|
| Command-Return | Create, Replace, Remove, Instruct, Extend or Upscale (the button next to the text field) |
| Esc | cancel the image being made, or stop Improve prompt (your text comes back) |
| Command-I | Improve prompt |
| Command-Z | right after Improve prompt: back to your own text |
| Delete | with a reference image's thumbnail focused (Tab to it): remove it |
| Option-Left / Option-Right | with a reference image's thumbnail focused: move it one place |
| Command-O | open an image to edit |
| Command-plus / Command-minus | zoom the image in or out |
| Command-0 | fit the image in the window |
| `[` and `]` | smaller and larger brush (typed as your keyboard types them; on many non-US layouts with Option, e.g. Option-8 and Option-9 on a Swedish one) |
| E | switch between brush and eraser |
| Command-Z | undo the last brush stroke, selection or Clear (while you type in a text field, it undoes typing; brushing on the image brings it back) |
| S | in Replace and Remove, with the image focused: switch between the Brush and Select tools |
| Arrow keys, Return | with the Select tool and the image focused: move a crosshair (Shift: farther) and select there (Shift-Return adds, Option-Return takes away) |
| Command-comma | Settings |

## Styles

Every style runs on the same model, so a new style downloads nothing. A style adds a description of its look
(medium, lines, colour, light) after your own words; no style names an artist, character, brand or font, but you can
type such names yourself. imagen remembers the last style across launches (the default is Photo · Standard).

| Section | Styles (Style menu) |
|---|---|
| Photo | Standard (default), Portrait, Cinematic, Product shot, Vintage film, Black & white |
| Painting & drawing | Art, Watercolour, Oil painting, Pencil sketch, Line art |
| Cartoon & anime | Cartoon, Manga/Anime |
| Comic | Modern superhero, 90s dark antihero, Silver Age, Noir graphic novel, Ligne claire, Indie comics |
| 3D & game | 3D animation, Pixel art, Isometric, Low poly |
| Design | Concept art |
| Uncensored (only while Uncensored content is on) | Uncensored photo, Uncensored painting, Uncensored illustration |
| Text | Text, Clean typography, Neon sign, Hand-lettered script, Chalkboard, Graffiti, 3D block letters, Vintage sign painting, Embossed metal, Embroidered patch, Retro 70s type, Logo / icon, Sticker, Poster |

For lettering, put the words in quotes: `the word "imagen"`, `a cafe sign that says "Open late"`. Text styles
letter the quoted text and are made at up to 1024×1024, where the letters stay legible. Spelling isn't guaranteed:
ordinary words usually come out right, while short made-up words or names are more reliable in capitals
(`"IMAGEN"` rather than `"imagen"`); make another if a letter is wrong.

Edit by instruction uses the chosen style. Replace uses only the style's section: a Photo style makes the new object
as a photograph (black and white with Black & white), any other style draws it in the picture's own style, so a
cartoon gets a cartoon object. Replace doesn't letter text; use Generate Image or Edit by instruction for lettering. Remove ignores the style.

## How to

**Create an image.** Choose **Generate Image** at the top of the sidebar, then a size (square, landscape or
portrait; the caption under the size buttons shows the pixel size on this Mac). Describe the image in the text field,
pick its look in the **Style** menu between the text field and the Create button, and press **Create**
(Command-Return). For lettering, choose a Text style and put the words in quotes. The first time, download a model
(see below). A progress bar shows while the image is made; **Cancel** (Esc) stops it. The finished
image shows on the canvas with **Show in Finder** and **Edit this**, is saved in the output folder and appears in the
history. If your Mac is short of free memory, a "Made smaller to fit free memory" note says the image was made at a
smaller size or with a smaller model. A note like "Made at 1024 × 1024, the largest size for this model" says the
model was used at the largest size imagen has measured for that work, below your Mac's usual size (for example with
reference images and only the 8-bit model installed on a 64 GB Mac).

**Use your own images.** In Generate Image, press **Add images…** (the photo button left of the text field) or drop
image files on the prompt bar. Up to three images show as numbered thumbnails above the prompt; refer to them by
number: "the woman from image 1 as a cartoon character", "the man from image 1 sitting in the armchair from image 2".
The Style menu still sets the look. Drag a thumbnail onto another to reorder them (or focus one and use
Option-Left/Right), and press its **×** (or Delete) to remove it; with none left, Create works from the text alone.
References are scaled to about half a megapixel each, and an image with references is made at up to 1024 × 1024
(1536 on Macs with 64 GB or more). Comic and Manga / anime styles leave out speech bubbles and captions when you use
references. **Hard limit:** when a reference (or, in Edit, the opened image) shows a face, descriptions asking for
nudity or sexual content are refused before anything runs, and anything sexualising minors is always refused; no
setting turns this off. Descriptions are checked in English, Swedish, German, French and Spanish. The references are
kept with the history item (as copies in `~/Library/Application Support/imagen/references/`, deleted when the item
goes), so **Use again** brings them back.

**Improve a prompt.** Type a short description and press **✨** at the right end of the text field (Command-I). The
description is rewritten in place for the chosen style (lighting, composition, detail), keeping your subject, count,
colours and any quoted words; it takes a few seconds and streams in as it's written. **Stop** (or Esc) keeps your own
text. Right after an improvement, **Back to your text** (Command-Z) puts your own words back; once you edit the new
text, it counts as your own text and Command-Z undoes typing as usual. An image made from an untouched improvement
keeps your own text in the history too (the PNG and history hold the description used). Improve prompt runs on the
text encoder of the installed image model, so it needs the same model as Generate Image (Settings → Models lists it
under the model's features).

**Download a model.** A fresh install has no model, so Generate Image, Replace, Remove and Edit by instruction are
greyed out, and a banner above the canvas says why: "Generate Image needs an image model. Download FLUX.2 Klein 4B
(8-bit), 8.3 GB, recommended for this Mac, to turn it on." Press **Download** in the banner, or open
**Settings → Models** (the banner's **Open Settings**) and press **Download** on any model. The model downloads once
from Hugging Face, with progress and **Cancel**; it resumes if interrupted. When it's done, the features turn on.
Settings → Models also shows each model's licence (with a link). imagen never downloads anything you didn't ask for.

**Why is a feature greyed out?** Each feature needs a model that supports it. When none of the installed models does,
the feature's buttons and controls are greyed out (their tooltips say "… needs a model. Download one in Settings →
Models."), and the banner names the model recommended for this Mac (or for the tier chosen in Settings) and its
download size. When model files are on this Mac but a check of them was cancelled, the banner offers **Check models**
instead, which may turn the feature on without a download. On a Mac with less than 16 GB of memory every feature
stays off, and the banner says so.

**Open an image to edit.** Choose **Edit** in the sidebar and **Open an image…**, press Command-O, drop an image on
the canvas, choose **Edit this** on a finished image
(or in a history thumbnail's context menu), use Finder's **Open With**, or start the app with a path. Images up to
100 megapixels and 300 MB open.

Opening an image always switches to Edit.

**Replace something.** In Edit, choose **Replace** and brush over the part to change (the mask shows as a light
tint). Use `[` and `]` or the slider for the brush size, **E** or the Brush button for the eraser, Command-Z or
**Undo** to take back a stroke, and **Clear** to start over. Describe what goes there ("a small wooden boat", "a hair dryer"),
choose a Photo style for a photo or any other style for a drawing or cartoon (the note under the field says which), and
press **Replace** (Command-Return). Only the brushed area changes, and the result keeps the photo's full size. Replace
paints only the brushed area, so to change what a person holds or does ("he is holding a hair dryer"), use **Edit by
instruction** instead.

**Remove something.** Choose **Remove** and brush over the object, a little beyond its edges. There is nothing to
type: imagen names what you brushed with Apple's image classifier, on your Mac ("bench", or just "object" when it
isn't sure), and asks the model to remove it. Press **Remove** (Command-Return). The result is blended in a little
beyond your brush, so no outline of the object is left, and its colour is matched to the photo around it.
With **LaMa** installed (Settings → Models, 217 MB, Apache-2.0), Remove fills the area from its surroundings instead:
under a second after the first use, which takes a few seconds to prepare the model, and nothing new is painted in.
A person is always removed whole by FLUX.2 Klein, so brushing over someone still needs that model.

**Zoom in and out.** Pinch on the trackpad, or hold Command and scroll, to zoom the image (up to 16 times); while
zoomed in, scroll with two fingers (or drag the finished result) to move around. The − and + buttons and the
percentage over the image's corner zoom too; click the percentage, or press Command-0, to fit the image again.
Double-click a finished result to zoom in on that spot. Switching between Replace, Remove, Instruct, Extend and
Upscale empties the text field, since a description for one means something else in the next.

**Edit by instruction.** Choose **Instruct** and describe the change ("make it night", "turn it into a
watercolour"); no brush is needed. The whole image is changed at the size the note under the text field gives (about
0.6 to 2.4 megapixels, depending on your Mac's memory), so the result is smaller than a large photo.

**Extend an image.** Choose **Extend**. Four layout buttons sit under the picker: **Wider 16:9**, **Taller 9:16**,
**Square** and **Zoom out** (one and a half times as wide and as tall, the image in the middle). The canvas shows the image inside a dashed outline
of its new size, with the new area hatched, and a note says the size the model will work at ("Will be made at
1536 × 864, then scaled to your image."). A layout the image already has, or one that would leave it too thin to work
on, is greyed out with the reason. Zoom out needs room for its first pass, which is as tall as the image: long
images (about 2.5:1 or longer at 1024, 4:1 at 1536) can't be zoomed out. Describing the whole scene is optional ("a park at dusk"); with no text, the model continues
what it sees. Press **Extend** (Command-Return). The original pixels are kept as they were; only the new area is
drawn, at the image's own scale (up to 64 megapixels, so imagen can always open the result again; larger results
are scaled down and the note says so). Zoom
out draws the sides first and then the top and bottom. Borders and frames repeat into the new area, so crop them off
first. Now and then the model repeats something from the picture in the new area (a second bench); press **Extend**
again for another try. A history item made without text reads "Extended to 16:9" (or the layout used).

**Upscale an image.** Choose **Upscale** (it needs the upscaler: Settings → Models, or **Download** in the banner,
31 MB). Pick **×2** or **×4**; the note says the size of the result ("Will be 3072 × 3072."). Press **Upscale**
(Command-Return). There is no text and no style: the model adds detail from the image alone. The result can be at most
64 megapixels, so a factor that would go over it is greyed out with the reason (×4 up to 2000 × 2000 pixels, ×2 up
to 4000 × 4000). The first upscale after a download (or a macOS update) prepares the model for this Mac, which takes a
few seconds; later ones start at once. On an M5 Pro a 1000 × 1000 photo takes about 10 seconds at ×2 and up to
half a minute at ×4, and the largest results (64 megapixels) take about 40 seconds (2000 × 2000 at ×4) to under two
minutes (4000 × 4000 at ×2). A history item reads "Upscaled ×2" (or ×4). Keep editing the result to upscale it again.

**Select an object with a click.** In Replace or Remove, choose **Select** in the Tool picker (or press **S** with the
image focused; it needs a SAM 2.1 model: Settings → Models, or **Download** in the banner, 457 MB for Large). Click an object: its
outline fills in as the mask. A plain click replaces the selection, **Shift**-click adds to it and **Option**-click takes
away from it (click the sky, then Option-click the lighthouse to keep the tower). **Select subject** picks the image's
main subject, and **Next outline** tries the next-best outline for the last click (a part instead of the whole, or the
other way round). Switch to **Brush** to touch up the edges; brush strokes and selections share one Undo (Command-Z) and
**Clear**. The first click after opening an image takes a moment while the image is read ("Preparing selection…"),
then each click takes a fraction of a second; the outline is grown by a few pixels, so the edit blends in. Without a
mouse, focus the image and use the arrow keys to move a crosshair and Return to select there.

**After an edit.** **Keep editing this** makes the result the image to edit, with a fresh mask; **Back to the
original** returns to the image and mask you started from. Every result is saved in the output folder.

**Use the history.** Click a thumbnail in the sidebar to show that image (an image Generate Image made also puts its
settings back, as Use again does; ⌘Z brings back text you had typed); its context menu (right-click) has
**Edit this**, **Use again** (its style, size, description and reference images back in Generate Image), **Copy
Image**, **Copy Prompt**, **Share…**, **Open** (in your default image app), **Show in Finder**, **Remove from History**
(the file stays) and **Move to Trash** (the item goes and the file moves to the Trash, where Finder's Put Back
restores the file). Removing waits while an image is being made. Copy Image, Share…, Open and Move to Trash act only on
the PNG file imagen saved; for anything else (a missing file, a folder) they are greyed out or leave the file alone.

**Use a model that needs a Hugging Face account.** Some models are only given to people who have accepted their
terms on Hugging Face: FLUX.2 Klein 9B is. They show "Needs account" in Settings → Models. To
download one:

1. Sign in on [huggingface.co](https://huggingface.co) (or make a free account) and open your **Settings → Access
   Tokens**. Create a token: a fine-grained token with only "Read access to contents of all public gated repos you can
   access" is enough, or a classic "Read" token. Copy it.
2. In imagen, open Settings (Command-comma) → **General** → **Hugging Face account**, paste the token and press
   **Save**. It says "Signed in as <your name>".
3. Open the model's page on Hugging Face (the model's row in Settings → Models links its licence; after a refused
   download, **Open model page** opens it) and accept its terms there. For FLUX.2 Klein 9B that is
   [huggingface.co/black-forest-labs/FLUX.2-klein-9B](https://huggingface.co/black-forest-labs/FLUX.2-klein-9B): agree
   to the FLUX Non-Commercial licence (access is granted at once).
4. Press **Download** in Settings → Models. If Hugging Face still refuses ("This model needs you to accept its terms
   on Hugging Face. Open the model page, accept, then try again."), press **Open model page**, accept, and download
   again.

**Manage models.** Open Settings (Command-comma) → **Models**. Each model shows what it's for, its features, size and
recommended memory. **Download** fetches one; **Remove…** deletes one after asking (parts another installed model
uses stay), and the features that need it turn off until you download a model again. When several models are
installed, each image uses an installed FLUX.2 Klein 9B listed for this Mac first, then the one recommended for
this Mac if it's there, else the best installed one the memory guard allows. To keep models elsewhere (an external disk), choose another **Models folder** under General; move the
files yourself if you want to keep them.

**See the version and licences.** Choose **imagen > About imagen**: the version, that images are for non-commercial
use, and the licence of imagen (GPL-3.0-or-later) and of each installed model, with a link to it.

## Privacy and security

Nothing leaves your Mac. The only network traffic is downloading models from huggingface.co, only when you press
Download (in Settings → Models or the studio's banner), from revisions pinned in the app, and, if you add a Hugging
Face token, one check of it with huggingface.co when you press Save. Every model file is checked against its SHA-256 hash when downloaded and when a models
folder is first used; re-checked if a file changes. The upscaler comes as a zip: imagen checks its whole layout before
unpacking it with its own unpacker, writes only the files it expects, and checks each of their hashes too. Click to
select reads the opened image on the Neural Engine in memory only; nothing about it is saved. There is no
telemetry and no account of imagen's own. A Hugging Face token is optional (Settings → General, for models marked
"Needs account"): it is kept in the Mac's Keychain, sent only to huggingface.co (its account check when you press Save,
and downloads of those models; never to the file CDN a download redirects to), and never written to the settings,
history, logs or the repo. Each saved PNG stores its prompt, style, model and seed in its metadata, so you
can tell how it was made; strip the metadata before sharing if you'd rather not share the prompt. Reference images
you use are kept as small copies (about half a megapixel) in `~/Library/Application Support/imagen/references/` so
**Use again** works, and deleted when their history item goes. The threat model, including the content limits and
what they don't catch, is in [SECURITY.md](SECURITY.md).

## Uncensored content

Settings → General → **Uncensored content** is off unless you turn it on, and asks you to confirm you are 18 or older and
will use it only for fictional adults. While it is on, the Style menu has an **Uncensored** section (Uncensored photo, Uncensored
painting, Uncensored illustration) that runs on Z-Image Turbo (download it from the banner or Settings → Models). Uncensored styles make images
from your description only: reference images stay listed but greyed out and aren't sent, ✨ Improve prompt rewrites with FLUX's text model
(which may tone a description down; the content limits check its answer),
and Edit by instruction needs another style (Remove, Extend and Upscale ignore the style); Replace takes an Uncensored
style only on an image imagen made (see below). The content
limits stay on and are stricter with an Uncensored style: any word for a child or an age under 18 is refused, even with no
sexual word. The finished image is not checked. Turning it off hides the section and the model again; adult images
already made stay in your history, and **Use again** on one brings back its description with Photo · Standard.

With an Uncensored style chosen, the **Characters and details** button beside the Style menu adds:

- **Characters:** a saved name and description of a fictional adult. Choosing one puts the description at the start
  of yours, so the same look comes back. **New Character…** and **Edit Characters…** make, change and delete them (up
  to 50); a description that mentions age or youth can't be saved.
- **Details:** Outfit, Setting, Lighting and Framing lists that add a short phrase at the end of the description.
- **Avoid** (only while Z-Image Base may make the image: picked first, or used when memory is short): Plastic
  skin, Cartoon look, Oversaturated colours, Harsh light, Busy background, Grain and noise and Extra people. Each one
  ticked steers Base away from it, on top of its built-in list. They are fixed choices, not a text field, and none of
  them is about age or the body. They last until you quit.

Right-click a history image made by Generate Image without reference images and choose **More like this** to make a
new image from the same description and style with a new seed. Uncensored thumbnails in the history are blurred until you
click one (Settings → General → Blur Uncensored thumbnails).

### Changing an image imagen made

Every Uncensored image imagen saves carries a **stamp** in its PNG: a code computed from its pixels with a key that
imagen makes on first use and keeps in this Mac's Keychain. Edits of a stamped image are stamped too. A copy keeps the
stamp; a screenshot, a re-saved copy or any change to the pixels loses it.

- **Replace with an Uncensored style:** open a stamped image, choose Replace, brush over a part and pick an Uncensored
  style (the Style menu offers them only for such an image). Z-Image remakes the brushed part from your description,
  keeping the light and framing, and the rest stays as it is.
- **Faces:** a sexual or nude edit of a photo that shows a face is refused, because the person may be real. A stamped
  image is exempt: imagen proves it made that image from text, so its faces are made up. Only this Mac's imagen can
  prove it; an image from another Mac is treated like any photo.
- **Stricter limits follow the image:** an edit of an image that carries a stamp, or uses one as a reference, is judged
  as an Uncensored request: any word for a child or an age under 18 is refused. An image made from such an image
  carries a mark that keeps this rule, even when nothing proves where it came from. Opening an Uncensored image from the history counts
  too, even if its file lost the stamp, and such edits are blurred in the history like Uncensored images.

The stamp guards against mistakes, not against the Mac's owner: the key is theirs.

## Licence of the images

The imagen code is licensed under the GNU General Public License, version 3 or later (GPL-3.0-or-later). Each model has its own licence, which Settings → Models links to next to its
Download button (FLUX.2 Klein 4B: Apache-2.0; FLUX.2 Klein 9B: FLUX Non-Commercial; Real-ESRGAN x4plus:
BSD-3-Clause; SAM 2.1 Tiny, Base+ and Large: Apache-2.0; Z-Image Turbo, Z-Image Base and Beyond Reality: Apache-2.0, run with the MIT-licensed z-image-swift code
inside the app). imagen is meant for **non-commercial use** of the images you make.

## What's new

### 0.1.0 (2026-12-23), the first public release

- Avoid for Z-Image Base: fixed choices (Plastic skin, Cartoon look, Busy background…) added to its negative prompt
  when Base may make an Uncensored image.
- Faster Remove with LaMa: an optional 217 MB model fills the brushed area in under a second; a person is still
  removed whole by FLUX.2 Klein.
- Model ranking (★ Good, ★★ Better, ★★★ Best) in Settings → Models, with a note on an installed model that a better
  installed one replaces and you can remove.
- SAM 2.1 Base+ and Large join Tiny for Click to select; Large is now recommended.
- More Uncensored models for 64 GB Macs: Z-Image Turbo at full precision, Z-Image Base and Beyond Reality (photos).
- Replace on imagen's own Uncensored images, proven by a stamp from this Mac's Keychain key.
- Uncensored extras: saved fictional characters, Details pickers, More like this, and blurred thumbnails.
- Uncensored content (optional, off): Settings → General adds three Uncensored styles for fictional adults, from a description
  only, on Z-Image Turbo (Macs with 48 GB or more); the content limits stay on and are stricter with them.
- Zoom and pan the canvas (pinch, Command-scroll, two-finger scroll); Remove needs no text; Replace, Remove and Extend
  blend into the photo with no visible seam.
- Click to select: in Replace and Remove, click an object and its outline becomes the mask (SAM 2.1 Tiny on the
  Neural Engine, an 80 MB download); Shift-click adds, Option-click takes away, Select subject picks the main subject.
- Upscale: make an opened image two or four times larger (up to 64 megapixels) with Real-ESRGAN on the Neural
  Engine; its 31 MB model downloads from Settings → Models.
- Extend: grow an opened image to 16:9, 9:16, a square, or zoom out; the new area is drawn around the original,
  which stays as it was.
- Optional Hugging Face account (Settings → General): with your own token, kept in the Keychain, imagen can download
  models marked "Needs account" once you've accepted their terms on Hugging Face.
- FLUX.2 Klein 9B, an optional larger model under the FLUX Non-Commercial licence, for Macs with 48 GB or more; it
  needs a Hugging Face account and, once installed, is used instead of 4B at full
  size.
- Use your own images: up to three numbered reference images in Generate Image ("the woman from image 1 as a manga
  character"), kept with the history item for **Use again**.
- ✨ Improve prompt (Command-I) rewrites a short description for the chosen style, streaming in; Esc or Command-Z
  gives your own text back.
- Settings → Models: a table of every model with what it's for, its features, size and recommended memory, and
  Download or Remove; this Mac's memory and the Tier menu sit above it. Features without a model are greyed out
  with a message saying which model turns them on, and a one-click Download.
- Choose the tier in Settings; Automatic picks it from this Mac's memory.
- Generate Image: make images from a description with one Style menu of 38 styles in seven sections, from
  cinematic photos to watercolour, comics, pixel art and lettering (neon signs, chalkboards, embroidered patches);
  Edit sits under it in the sidebar.
- Pixel art images are finished into real square pixels.
- Edit an opened image: Replace and Remove with a brush, Edit by instruction without one; brushed edits keep the
  photo's full resolution.
- Model setup: the recommended model for your Mac downloads with one click; each image's model and size are picked
  from your Mac's memory and the installed models.
- Memory guard, history, Settings (General: folders, theme; Models: tier and models), About, `--version`.
- Packaged as a signed, notarized DMG (built with scripts/release.sh).

Older versions are listed in [CHANGELOG.md](CHANGELOG.md).

## Roadmap

Milestone 2 is done: Extend, Upscale, click to select, the Hugging Face account and the optional FLUX.2 Klein 9B.
The Qwen-Image models (better lettering and instruction edits) were dropped from it: no Swift MLX package runs them,
and imagen uses existing packages rather than porting model pipelines. They come back if such a package appears.

## Tests

```sh
swift test
swiftlint --strict  # if installed (brew install swiftlint)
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
`StudioGPUTests.testAReferenceAsACartoonAndAMangaCharacterThroughTheStudio` adds `IMAGEN_CHECK_REFERENCE` (a
portrait) as image 1 and makes it a cartoon and a manga character at the medium tier, writing `r3-*.png` to
`IMAGEN_CHECK_OUTPUT`. `ReferenceImproveGPUTests` runs Create with two references (`IMAGEN_CHECK_REFERENCES`, two
paths separated by a comma) and Improve prompt in three styles, writing `r2-*` files to `IMAGEN_CHECK_OUTPUT`.
`ExtendGPUTests` (needs `IMAGEN_CHECK_SOURCE`; takes `IMAGEN_FORCED_TIER` and `IMAGEN_CHECK_OUTPUT`, `x-*.png`) runs
Extend Wider, Zoom out, a 1500 × 500 strip zoomed out (skipped where the tier's size can't) and an odd-sized crop
made taller, and checks the
original pixels come back unchanged. `StudioGPUTests.testExtendsAPhotoTwiceThroughTheStudio` extends
`IMAGEN_CHECK_SOURCE` wider with no text, keeps the result and extends it taller (`extend-*.png`):

```sh
IMAGEN_MLX_TESTS=1 IMAGEN_CHECK_SOURCE=<photo> IMAGEN_CHECK_OUTPUT=<folder> swift test --filter ExtendGPUTests
```

`UpscaleGPUTests` runs the real upscaler on the Neural Engine through the job runner: ×4 and ×2 of a generated image
(or `IMAGEN_CHECK_SOURCE`), the compiled-model cache, and the memory peak at 64 megapixels (`testPeakAt64MPTimesFour`
and `testPeakAt64MPTimesTwo`, each run alone). It downloads nothing and skips unless the upscaler is installed; its
files are hard-linked into a temporary models folder, so nothing is written next to yours. Results go to
`IMAGEN_CHECK_OUTPUT` as `u-*.png`. `StudioGPUTests.testUpscalesAPhotoTwiceThroughTheStudio` upscales
`IMAGEN_CHECK_SOURCE` ×2 through the Edit screen's state, keeps the result and upscales it ×2 again (`up-*.png`):

```sh
IMAGEN_MLX_TESTS=1 swift test --filter UpscaleGPUTests
```

`SelectGPUTests` runs SAM 2.1 Tiny on the Neural Engine through the job runner: a generated disc and rectangle
(IoU ≥ 0.9), one encoding per image, the compiled cache, CPU against Neural Engine, and the memory peak (`testPeak`, run
alone). `IMAGEN_CHECK_SOURCE` with `IMAGEN_CHECK_POINT` (`x,y` fractions) also clicks a photo; results go to
`IMAGEN_CHECK_OUTPUT` as `s-*.png`. `SelectRemoveGPUTests` (needs FLUX and SAM, and `IMAGEN_CHECK_SOURCE`) clicks the
README lighthouse's tower and removes it, then selects the sky without the tower and replaces it:

```sh
IMAGEN_MLX_TESTS=1 swift test --filter SelectGPUTests
IMAGEN_MLX_TESTS=1 IMAGEN_CHECK_SOURCE=<lighthouse> IMAGEN_CHECK_OUTPUT=<folder> swift test --filter SelectRemoveGPUTests
```

`Klein9BPeakTests` measures FLUX.2 Klein 9B's peak memory for one catalog cell (kind × side) per process, straight
through the engine; `scripts/measure-9b-peaks.sh` runs every cell and prints the `peaks` array for
`catalog.json`. It needs the variant installed and downloads nothing:

```sh
scripts/measure-9b-peaks.sh
```

### Screenshots

Debug builds open in a fixed state when `IMAGEN_SCREENSHOT_STATE` is set, so the README screenshots can be taken
without using the window by hand (release builds ignore it). No state starts a job or a download, and the history
shows only the state's own image:

| `IMAGEN_SCREENSHOT_STATE` | Shows |
|---|---|
| `edit-mask` | Edit, Replace: the image `IMAGEN_SCREENSHOT_IMAGE` names, brushed over its lower middle, with a description |
| `edit-empty` | Edit with no image open |
| `no-models` | Generate Image with a description, greyed out as on a fresh install whatever is installed: the banner offers the model recommended for this Mac (use an empty `IMAGEN_MODELS_ROOT` to see its full size) |
| `done` | Generate Image showing the finished image `IMAGEN_SCREENSHOT_IMAGE` names |
| `create-references` | Generate Image with the reference images `IMAGEN_SCREENSHOT_REFERENCES` names (paths separated by `:`) over the prompt |
| `improve` | Generate Image with an improved description (`IMAGEN_SCREENSHOT_PROMPT`) and Back to your text, for the user's text `IMAGEN_SCREENSHOT_ORIGINAL` |
| `extend` | Edit, Extend: the image `IMAGEN_SCREENSHOT_IMAGE` names with the layout `IMAGEN_SCREENSHOT_LAYOUT` (`wider`, `taller`, `square` or `zoomOut`; default `wider`) chosen and its new size outlined |
| `upscale` | Edit, Upscale: the image `IMAGEN_SCREENSHOT_IMAGE` names with the factor `IMAGEN_SCREENSHOT_FACTOR` (`2` or `4`; anything else ×2) chosen |
| `select` | Edit, Replace with the Select tool: the image `IMAGEN_SCREENSHOT_IMAGE` names, clicked at `IMAGEN_SCREENSHOT_POINTS` (`x,y` fractions separated by `;`, `+` to add or `-` to take away; default the centre) with the installed SAM model |
| `styles` | Generate Image with the style `IMAGEN_SCREENSHOT_STYLE` names (a style's key such as `poster`; default the 90s dark antihero style), showing the image `IMAGEN_SCREENSHOT_IMAGE` names (if any) |

`IMAGEN_SCREENSHOT_PROMPT` sets the description and `IMAGEN_SCREENSHOT_STYLE` the style of `styles`,
`create-references` and `improve`. For example:

```sh
swift build
IMAGEN_MODELS_ROOT="$(mktemp -d)" IMAGEN_SCREENSHOT_STATE=no-models .build/debug/Imagen
```

`IMAGEN_SCREENSHOT_SETTINGS` (`general` or `models`) also opens Settings on that tab.

Then capture only the app's window (`screencapture -o -l <window id>`). To make the size caption match the image,
set `IMAGEN_FORCED_TIER` (`small`, `medium`, `large` or `xlarge`; debug builds only) for that launch: it wins over the
Tier setting for that launch and is never saved.

## Acknowledgements

Upscale uses Real-ESRGAN x4plus by Xintao Wang et al. ([xinntao/Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN)),
"Copyright (c) 2021, Xintao Wang", under the
[BSD-3-Clause licence](https://github.com/xinntao/Real-ESRGAN/blob/a4abfb2979a7bbff3f69f58f58ae324608821e27/LICENSE),
in the Core ML conversion published as `VincentGOURBIN/RealESRGAN-CoreML` on Hugging Face.

Click to select uses SAM 2 by Meta ([facebookresearch/sam2](https://github.com/facebookresearch/sam2)),
"© Meta Platforms, Inc. and affiliates", under the
[Apache-2.0 licence](https://github.com/facebookresearch/sam2/blob/0c5f8c54321b08c451d7680e12892f8017f819ca/LICENSE), in
Apple's Core ML conversion published as `apple/coreml-sam2.1-tiny` on Hugging Face.

## License

Copyright © 2026 Johan Zetterström. imagen is free software: you can redistribute it and/or modify it under the terms
of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or
(at your option) any later version. It is distributed WITHOUT ANY WARRANTY; see [LICENSE](LICENSE) for details.
