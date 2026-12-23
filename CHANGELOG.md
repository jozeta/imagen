# Changelog

All notable changes to imagen are listed here, newest first.

## Unreleased

## 0.1.0 (2026-12-23), the first public release

- **Avoid for Z-Image Base:** when Base may make an Uncensored image, the Characters and details menu offers Avoid
  choices (Plastic skin, Cartoon look, Oversaturated colours, Harsh light, Busy background, Grain and noise, Extra
  people) that are added to its negative prompt.
- **Models you no longer need:** Settings → Models notes an installed model that a better installed one of the same
  kind replaces ("SAM 2.1 Large is better and used instead. You can remove this one.").
- **Faster Remove with LaMa:** an optional 217 MB model (Settings → Models, Apache-2.0) fills the brushed area from
  its surroundings in under a second instead of redrawing it with FLUX.2 Klein; Remove works with LaMa alone. A person
  is still removed whole by FLUX.2 Klein.
- **Model ranking:** Settings → Models ranks each model against the others that do the same job: ★ Good, ★★ Better,
  ★★★ Best. With several of a kind installed, imagen uses the best one that fits the Mac.
- **More selection models:** SAM 2.1 Base+ (166 MB, Better) and Large (457 MB, Best, now recommended) join Tiny for
  Click to select; clicks are as fast once loaded, and the first use takes longer.
- **Sharper Uncensored images on 64 GB Macs:** Z-Image Turbo (bf16) runs the same download at full precision; the
  4-bit model is now called Z-Image Turbo (4-bit). Removing either removes both, and the question says so; while another model uses the same files, the row says which instead of offering Remove.
- **Replace on imagen's own Uncensored images:** every Uncensored image is stamped (a code from its pixels and a key in
  this Mac's Keychain), and so are edits of it. Replace can use an Uncensored style on a stamped image, run on Z-Image,
  and a stamped image is exempt from the face rule (its faces are made up). Any edit of a stamped image, or a Generate
  Image with one as a reference, refuses every word for a child or an age under 18, and images made from it keep that
  rule.
- **Two more Uncensored models (64 GB):** Beyond Reality (Z-Image), a photo-realism fine-tune used for Uncensored photo,
  and Z-Image Base, slower, with a built-in negative prompt against common flaws. Each adds a 12.3 GB download to
  Turbo's.
- **Settings → Models:** models are grouped by what they are used for, smallest recommended memory first.
- **Renamed:** Adult content is now called Uncensored content (Settings, the Style menu's Uncensored section and
  styles, messages); saved settings and history carry over.
- **Licence:** imagen's code is now GPL-3.0-or-later (was MIT), so GPL-licensed engines can be used. Model
  licences are unchanged.
- **History:** clicking a Generate Image thumbnail also puts its settings back (description, style, shape and
  references, as Use again); ⌘Z brings back text you had typed.
- **Characters and details (Uncensored styles):** saved characters (a name and description of a fictional adult, checked
  by the content limits) and Outfit, Setting, Lighting and Framing phrases, from a button beside the Style menu.
- **More like this:** a history image's menu makes a new image from its description and style with a new seed.
- **Blur Uncensored thumbnails:** on by default (Settings → General); an Uncensored thumbnail unblurs once you click it.
- **Uncensored content (optional, off):** Settings → General → Uncensored content, confirmed with "I am 18 or older, and I'll
  use this only for fictional adults.", adds an Uncensored section (Uncensored photo, Uncensored painting, Uncensored illustration) to the Style menu. Uncensored
  styles run on a second engine, Z-Image Turbo (Apache-2.0, 20.5 GB, recommended from 48 GB; measured at 31 GB at
  768, 43 GB at 1024 and 53 GB at 1536), from a description only: references aren't sent, Improve works (on FLUX's encoder, with Uncensored instructions), and Replace
  and Edit by instruction need another style. The content limits stay on, stricter with an Uncensored style (any word for
  a child or an age under 18 is refused on its own). Turning it off hides the styles and the model, stops a Z-Image
  download and frees its memory. About lists the Z-Image code's licence.

- **Zoom and pan:** the image being edited and a finished result can be zoomed up to 16 times: pinch on the trackpad,
  Command-scroll, the − / + buttons over the image, or Command-plus and Command-minus; two-finger scrolling (or
  dragging a result) moves around while zoomed, and the percentage button or Command-0 fits the image again.

- **The text field empties when you switch edits:** choosing another of Replace, Remove, Instruct, Extend and Upscale
  starts with an empty field.

- **Remove needs no text and leaves no ghost:** the "What are you removing?" field is gone. imagen names what you
  brushed with Apple's on-device image classifier and asks the model to remove it ("remove the object" when it
  isn't sure), which takes the object out cleanly where filling the hole left a faint outline of it. The result is
  blended in a little beyond the brush. Brushing over a person or what they wear removes the person, never their
  clothes, and the name goes through the content limits like typed text.

- **Replace stays inside the brush:** the new object is no longer faded at its edges or spread past the brushed area;
  the seam is softened just inside the brush, so nothing outside it changes.

- **Edits match the photo's colour:** Replace and Remove take out the model's slight colour shift (a fill a few levels
  darker than the sky around it showed as a band), measured on the photo around the brushed area.

- **Extend's seam is gone:** the new strips are toned to meet the photo along each seam, the correction fading out
  across the strip, so no line shows where the photo ends (the model's strips came out up to 30 levels off).

- **History menu:** right-clicking a thumbnail in the sidebar now also offers Copy Image, Copy Prompt, Share…, Open,
  Remove from History (keeps the file) and Move to Trash.

- **Replace matches the picture:** Replace no longer adds the chosen style's own words. With a Photo style the new
  object is made as a photograph (black and white with Black & white); with any other style it is drawn in the
  picture's own style, so a cartoon gets a cartoon object. A note under the field says which, and that changing what
  a person holds or does is a job for Edit by instruction. The field's hint now reads "What goes in the brushed area".

- **Stop while memory is freed:** pressing Stop while a job or a click frees other models' memory now stops it there
  and ends the job as stopped, rather than freeing the rest (the click-to-select model stays ready) and reporting
  "not enough memory".

- **Model folders:** a model whose folder holds files imagen never installed or checked (such as a converted
  `mlx-prequantized` copy of the weights or an extra weights file, which the model package would load) is no longer
  loaded; imagen names the file and asks for it to be removed.

- **Milestone 2 is done.** The Qwen-Image models were dropped from it: no Swift MLX package runs them.

- **Click to select:** Replace and Remove have a Tool picker: **Brush** or **Select**. With Select, a click on an object
  outlines it as the mask with SAM 2.1 Tiny (Apache-2.0, Meta; Apple's Core ML conversion) on the Neural Engine,
  falling back to the CPU when the Neural Engine can't run it. A plain click replaces the selection, Shift-click adds
  and Option-click takes away; **Select subject** picks the image's main subject (on-device Vision) and **Next
  outline** tries the next-best outline for the last click. Brush strokes and selections share one Undo (Command-Z,
  "Undo Selection") and Clear; the brush touches up the edges. **S** switches tools, and the arrow keys and Return
  select without a mouse. The first click on an image reads it (a few seconds the first time the model is prepared,
  then well under a second), and later clicks take about a fifth of a second. The 80 MB model is listed in Settings →
  Models with its own Download button; without it the Select tool is greyed out with a banner that offers it. The
  chosen tool is remembered.

- **Upscale:** Edit has a fifth action. Choose **×2** or **×4** and press **Upscale** to make the opened image two
  or four times larger with Real-ESRGAN x4plus (BSD-3-Clause, © 2021 Xintao Wang) on the Neural Engine, falling back
  to the CPU when the Neural Engine can't run it. No text and no style: the model works from the image alone. The
  result can be at most 64 megapixels; a factor that would go over it is greyed out with the reason. The 31 MB model
  is listed in Settings → Models with its own Download button, unpacked by imagen's own checked unpacker, and prepared
  for the Mac on first use (a few seconds, then cached). A history item reads "Upscaled ×2" (or ×4). About shows the
  model's copyright line.

- **FLUX.2 Klein 9B (optional):** Settings → Models lists **FLUX.2 Klein 9B**, a larger model under the FLUX
  Non-Commercial licence: a 27.0 GB download with the Qwen3-8B text encoder, made 8-bit when it loads. Hugging Face
  gives it only to a signed-in account that accepted its terms, so it shows "Needs account" and is never the
  recommended model. Its recommended memory comes from its measured full-size memory use with a margin for the
  run-to-run spread: 48 GB (smaller Macs see "Needs more memory"). Once installed, it is used for every feature
  instead of 4B from 48 GB up (✨ Improve prompt with it only when Generate Image would use it), but only at
  the full image size: when it doesn't fit there, an installed 4B model makes the image at the full size instead (only
  a Mac with nothing but 9B makes a smaller 9B image). Elsewhere it is a last resort.
- **Memory guard:** the model kept from the previous image is unloaded only when that could help: when the image needs
  another model (or the models folder changed), or when its memory would allow a larger size or a better model. A
  model the image uses anyway at the size it can get stays loaded, so it isn't reloaded for nothing.

- **Extend:** Edit has a fourth action next to Replace, Remove and Instruct. Choose **Wider 16:9**, **Taller 9:16**,
  **Square** or **Zoom out** (1.5 times on every side), optionally describe the whole scene, and press **Extend**:
  the canvas previews the new size with a dashed outline and the new area hatched, and the model draws the new area
  around the image while its original pixels stay exactly as they were. The result keeps the image's own scale (up
  to 64 megapixels, so the result always opens again). Layouts the image can't use are greyed out with the reason. A history item made without text
  reads "Extended to 16:9" (or the layout used). Extend goes through the same content limits and memory guard as
  every other edit.

- **Hugging Face account (optional):** Settings → General has a Hugging Face account section. Paste an access token
  and press Save: imagen checks it once with Hugging Face ("Signed in as <name>") and keeps it in the Mac's Keychain;
  Remove deletes it. Models marked "Needs account" in Settings → Models can then be downloaded; the token is sent only
  to huggingface.co, only for those models, and never to the file CDN. When Hugging Face refuses such a download, the
  message says to accept the model's terms, with an **Open model page** button. Without a token, those models say
  "Sign in to Hugging Face in Settings → General to download this model.", and a feature whose recommended model needs
  an account says so in the studio's banner, with **Sign in…** (Settings → General) and **Open Settings** (Models).
  Removing the token stops the downloads of those models that are running.

- **Use your own images:** Generate Image takes up to three reference images (**Add images…** next to the text
  field, or drop image files on the prompt bar), shown as numbered thumbnails above the prompt with a remove button;
  drag to reorder, or focus one and use Delete and Option-Left/Right. Refer to them as "image 1", "image 2"… The
  references are kept with the history item, and a thumbnail's new **Use again** puts its style, size, description
  and references back. Comic and Manga / anime styles ask for no speech bubbles or captions with references.
- **✨ Improve prompt** (Command-I) at the right end of the text field rewrites the description for the chosen style
  with the installed model's text encoder, streaming in; Stop or Esc keeps your text, and Command-Z right after an
  improvement puts it back. An image made from an untouched improvement keeps your own text in the history too.
  Settings → Models lists Improve prompt among each model's features, and the button is greyed out without one.
- With a face in a reference image or in the image opened in Edit, descriptions asking for nudity or sexual content
  are refused before anything runs; anything sexualising minors is always refused. Descriptions are checked in
  English, Swedish, German, French and Spanish.
- The minors check also catches ages under 18 written as "12yo", "12 y/o", "12yrs", "12-årig", "12-åring", or spelled
  out ("twelve-year-old", "tolv år", "tolvårig", "zwölf Jahre", "douze ans", "doce años"), and Swedish "flicka" and
  "pojke"; year words count by stem ("mit 12 Jahren", "12-åringen"). Spelled-out numbers only count as an adult
  age when they really make one number ("twenty-one", "dix-huit"), so "thirty twelve-year-olds" is still a minor;
  "ago" no longer lets through ages with "old" or across punctuation, words like "twelveyo" or "tolvårs" count, as do
  "aged 12", "im Alter von zwölf", halves ("two and a half years old") and full-width or other Unicode digits. Improve
  prompt no longer stops on "… 12 years" mid-stream when the next word is "ago", and waits for a half-streamed word
  before judging it. Age lists ("ages 12 to 14", "12-30 years old") invisible characters inside or between words in any mix, lists and approximate ages after an age word ("aged 30 and
  12", "aged about 12") are caught. A nudity word together with an invisible or control character inside a word is refused; whitespace and line breaks
  never count as invisible, and long number lists without an age word are no longer refused;
  numbered lists ("ages 18. 19. 12") and "åldrarna 12 och 13" are caught, and "aged 25 or older, 3 poses" is no
  longer refused, while "aged 19 or maybe 13", "aged 30, like 12", "aged 30 or under about 12", "ages 18, 19 or
  younger 12" hedges in Swedish, German, French and Spanish, and "more or less" (also after
  "åldrarna" or "under") are. Hedges and bounds before a year word are read through
  ("12 or so years old", "12ish", "twelvish", "12 more or less years old", "12 o así años", "12 or more years old",
  "12 and downwards years old", "12 och nedåt år", "12 oder aufwärts Jahre"); a bound is judged by its number, so
  "30 or younger years old" stays an adult's age and "2 or more 30-year-olds" a count. A hedge or comparison joins a
  minor's age to a second number with an age word, with or without "or" ("12 or maybe 30 years old", "12 about 30
  years old", "12 omkring 30 år", "12 ou près de 30 ans", "12 or younger than 30 years old"), while "zwei über
  30-jährige", "2 nearly 30-year-olds", "dos de treinta años" and "8 from 20 years old" stay counts.
- Generate and Improve prompt wait while files are still opening as reference images.
- Reference images on a Mac whose recommended model isn't installed (for example only the 8-bit model on a 16 GB
  Mac) no longer stop with "size unavailable"; when a model has no larger measured size for reference work, the note
  says "Made at 1024 × 1024, the largest size for this model" instead of "Made smaller to fit free memory".
- A model file that goes missing while an image or Improve prompt starts says to download the model again, instead
  of an engine error.
- The banner over the canvas offers **Check models** whenever model files on this Mac are unchecked, and with a Tier
  chosen in Settings it says "recommended for the chosen tier", as Settings → Models does.
- After a cancelled model check, the banner over the canvas offers **Check models**, and Settings → Models a
  **Check** button, for a model whose files are already on this Mac, instead of a download (not while a model
  downloads). A model whose check fails while an image starts gives way to another installed model. The banner
  shows why a download was refused (for example a model that needs a Hugging Face account), and a failed download's
  message stays with its model when another model starts downloading.
- **Settings → Models:** Settings has General and Models tabs. Models shows this Mac's memory and tier ("This Mac:
  64 GB · Extra large", with the memory each tier covers) and the Tier menu, then a table of every model: what it's
  used for, the features it turns on, its size, the memory it's recommended for, and Download (with progress and
  Cancel) or Remove (after asking; parts another installed model uses stay). Badges mark the model recommended for
  this Mac and models meant for more memory (downloadable after a warning).
- Features without an installed model are greyed out (Generate Image's Style menu and Create; Edit's
  Replace/Remove/Instruct, brush, text and button) with tooltips, and a banner above the canvas says which model
  turns them on, with Download and Open Settings.
- Models download only when you press Download: the download question before the first image is gone, and an image
  never starts a download. Each image uses the model recommended for this Mac if it's installed, else the best
  installed one the memory guard allows. A model that fails its check shows as not installed, with Download.
- One **Generate Image** section in place of the Photo, Art & Cartoon and Text profiles, with **Edit** under it in
  the sidebar (the Create/Edit tabs at the top are gone). One Style menu holds every style in sections — Photo,
  Painting & drawing, Cartoon & anime, Comic, 3D & game, Design, Text — and is used by Generate Image, Replace and
  Instruct; the default is Photo Standard. Ten new Text styles: Clean typography, Neon sign, Hand-lettered script,
  Chalkboard, Graffiti, 3D block letters, Vintage sign painting, Embossed metal, Embroidered patch and Retro 70s type
  (Logo / icon, Sticker and Poster moved into Text). Every Text style is made at up to 1024 × 1024. The last chosen
  style is remembered (an earlier profile choice is read once); history items keep their style. PNG metadata
  records the section and style ("Text / Neon sign") and no longer a profile.
- A finished model check gives way at once to the image's next step instead of showing "Checking models…" through
  the model load. A model file that failed its check counts in full in the size left to download.
- Settings says the models folder and model deletes are locked while models are being checked, too.
- A `-forcedTier` launch argument is no longer saved as the Tier setting; only an earlier saved choice is moved over.
- An image is kept when the history can't be written: a note under it says where it was saved (and, when the
  history file can't be read or replaced, names that file) instead of the job failing.
- Model files are checked against SHA-256 when downloaded and when a models folder is first used (a folder chosen in
  Settings, or files from an earlier version), showing "Checking models…" with Cancel; a file that changes is checked
  again. A model that fails its check is offered for download again; its files are never silently deleted.
- Free memory is checked again after the model kept from the previous image is unloaded, so a second image is no
  longer made smaller than the first for no reason. Remove with an object name is checked against its own, larger
  memory need.
- Small edits are scaled up for the model instead of refused; images under 64 × 64 pixels are refused with a clear
  message, and so are areas too long and thin to edit. A long, thin brushed area gets more surrounding image.
- Remove with a Photo style keeps a photographic fill.
- The download question shows only what is still missing, counting a stopped download's progress.
- History previews are read under the same file checks and size limits as opening an image.
- Pixel art images are finished into real square pixels.
- Stopping an image is more robust: a cancel before the model has loaded no longer loads it first, and a job
  cancelled right after it starts keeps the models folder locked until it has really stopped.
- The Tier setting is stored under a new name (an earlier choice is moved over once); no tier warning is shown on a
  Mac that isn't supported.
- Choose the tier in Settings; Automatic picks it from this Mac's memory. A tier above this Mac's own is
  allowed, with a warning; the memory guard still checks every image. It replaces the hidden "Work as a smaller
  Mac" setting.
- Three profiles — Photo, Art & Cartoon and Text — each with a style menu; 23 new styles in groups (photo,
  cartoon, comics, painting & drawing, game, design) beside the earlier five looks, all on the same model, so
  nothing new downloads. Each profile remembers its last style. History and PNG metadata record the profile and
  style ("Art & Cartoon / Watercolour"). Earlier history items keep their look (Cartoon, Manga/Anime and Art are
  now styles of Art & Cartoon).
- README: how-tos for every task, every setting with its default, the keyboard shortcuts, the model and image sizes
  for each memory tier with their download sizes, a roadmap, and new screenshots (a finished image, a brushed mask
  and the download question).
- SECURITY.md: the threat model (what is protected, untrusted input, trust boundaries, top risks).
- Packaged as a signed, notarized DMG for macOS 15 or later on Apple Silicon.
- Settings (Command-comma): output folder, models folder, dark or light theme, and this Mac's memory and tier.
  Changes apply to the next image.
- Models on disk: see each downloaded model's size and delete it (after asking).
- About imagen: the version, that images are for non-commercial use, and the licences of imagen and each installed
  model.
- `--version` prints the version and quits.
- Undo stays available while typing in a text field.
- Create images from a description with profiles.
- Images are generated on this Mac with FLUX.2 Klein 4B (MLX).
- Edit an opened image: brush over something to replace or remove it, or describe a change.
- Open images with Command-O, by dropping them on the canvas, from the history ("Edit this"), from Finder
  ("Open With") or from the command line (`swift run Imagen <path>`).
- Design for the first version: profiles, automatic model setup, text to image, Replace, Remove
  and Edit by instruction (docs/superpowers/specs/2026-12-21-imagen-design.md).

## Before 0.1.0

- Project created (2026-12-21).
