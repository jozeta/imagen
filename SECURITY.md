# Security Policy

## Reporting a vulnerability

Please **do not open a public issue** for security problems.

If this project is hosted on GitHub, report it privately through the repository's **Security** tab
→ **Report a vulnerability**. Include what you found, how to reproduce it, and the impact you expect.

This is a personal project maintained in spare time. You can expect an acknowledgement within a
week, and fixes as soon as practical.

## Supported versions

Only the latest version on the `main` branch receives security fixes.

## Threat model

imagen is a native macOS app that makes and edits images on the Mac with local AI models. It is **not sandboxed**:
it ships outside the App Store as a DMG, signed with a Developer ID, notarized by Apple and built with the hardened
runtime. It has no account, no login, no token, no telemetry and no server of its own.

### Assets

- The user's images (the ones they open and the ones imagen makes) and their prompts.
- The integrity of the model files, which are large binaries loaded into the GPU process.
- The user's Mac: its memory (a model that doesn't fit could swap it to a crawl) and disk space.

### Untrusted input

- **Opened image files** (Command-O, drag and drop, Finder's "Open With", a path on the command line).
- **Downloaded model files** and the responses of Hugging Face and its CDN.
- **Prompts**, which are only ever passed to the model as text, never run or interpreted otherwise.
- The settings (`~/Library/Preferences`) and the history file (`~/Library/Application Support/imagen/history.json`),
  which a user or another program could edit.

### Trust boundaries

- **imagen ↔ huggingface.co.** The only network traffic. Every request goes to
  `https://huggingface.co/<repo>/resolve/<40-hex revision>/<file>`, with a revision pinned in the model catalog that
  ships inside the app (it is never fetched live). No credentials or cookies are sent. Redirects are followed only to
  `https` Hugging Face hosts (`huggingface.co`, `*.huggingface.co` and `*.hf.co`, its file CDN). Each file is hashed with SHA-256 while it
  downloads and only moves into place when its size and hash match the catalog. Every model file is checked against
  SHA-256 when downloaded and when a models folder is first used (a folder chosen in Settings, or files from an earlier
  version); re-checked if a file changes (its size or modification date differs from those recorded when it last
  matched). A file that fails is never used or silently deleted; its model shows as not installed, with Download. Nothing is
  downloaded unless the user presses Download for that model (Settings → Models, which shows its size and licence, or
  the studio's banner for a greyed-out feature); an image job never downloads anything, it only uses installed models.
- **imagen ↔ the image engine package** (`flux-2-swift-mlx`, pinned to an exact version). The package can download
  models itself; imagen never lets it. It is only given a model after imagen has checked that every file of it is
  installed and verified (each component's pinned revision recorded, every file the catalog's size, with the size and
  modification date recorded when its SHA-256 last matched), and it is pointed at
  imagen's own models folder and text encoder.
- **imagen ↔ user-chosen files.** Opened files are checked before they are decoded: symlinks are resolved, only
  regular files are read, and files over 300 MB or images over 100 megapixels are refused. Decoding is left to macOS
  (ImageIO). Results are written as new PNG files in the output folder; an existing file is never overwritten, the
  image the user opened included.

### Top risks

| Risk | Mitigation |
|---|---|
| A tampered or swapped model file (a compromised mirror, CDN or network path, or a models folder from elsewhere) | Pinned revisions and SHA-256 for every file, checked when downloaded and when a models folder is first used, re-checked if a file changes; host allowlist for redirects; HTTPS only |
| A crafted image exploiting the image decoder | Size limits before decoding (300 MB, 100 MP), regular files only, the OS decoder (ImageIO) rather than our own parser |
| Prompts or images leaving the Mac | No telemetry, analytics or crash reporting; the only requests are model downloads, which carry no user data |
| Prompts shared by accident inside an image | Each PNG stores its prompt, style, model and seed in its metadata, so a result can be traced and made again; the README says so, for users who strip metadata before sharing |
| A model that doesn't fit in memory | The memory guard checks free memory against measured peaks and uses a smaller size first, then a smaller model, or stops with a message |
| A forged or corrupt history or settings file | History that can't be read is moved aside and starts empty; a stored folder that isn't an absolute path, or a stored tier that can't be read, is ignored (the tier falls back to Automatic) |

Out of scope: an attacker who can already write to the user's files. Installed model files are checked by revision
and by a stamp (each file's size and modification date when its SHA-256 last matched) when they are loaded, not hashed
again, so someone with write access to the models folder could replace a file with one of the same size and set its
date back. Such an attacker could change the app itself as well.
