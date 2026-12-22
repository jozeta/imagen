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
runtime. It has no account of its own, no telemetry and no server of its own. A Hugging Face access token is optional
(Settings → General), only for downloading models marked "Needs account".

### Assets

- The user's images (the ones they open, the reference images they add and the ones imagen makes) and their prompts.
- The integrity of the model files, which are large binaries loaded into the GPU process.
- The user's optional Hugging Face access token.
- The user's Mac: its memory (a model that doesn't fit could swap it to a crawl) and disk space.

### Untrusted input

- **Opened image files** (Command-O, drag and drop, Finder's "Open With", a path on the command line).
- **Reference image files** (Add images… in Generate Image, or files dropped on the prompt bar): read through the same
  checks as opened files, then scaled to at most 0.5 megapixels before the model sees them.
- **Downloaded model files** and the responses of Hugging Face and its CDN, including the upscaler's zip archive
  (see "imagen ↔ the upscaler's archive" below) and the selection model's Core ML packages.
- **Prompts**, which are only ever passed to the model as text, never run or interpreted otherwise.
- The settings (`~/Library/Preferences`) and the history file (`~/Library/Application Support/imagen/history.json`),
  which a user or another program could edit. That includes each history item's `references` names: a name is used
  only if it is a plain `<letters, digits, ->.png` file name, read from imagen's own `references` folder (no paths, no
  `..`), so a forged history can't point imagen at another file to open or delete. An item's Extend `layout` is one of four
  fixed names, used only for its label; an unknown one is ignored. An item's `upscaleFactor` is 2 or 4, used only for
  its label; anything else is ignored.

### Trust boundaries

- **imagen ↔ huggingface.co.** The only network traffic: model downloads, and the optional token check when the user
  presses Save in Settings → General (see below). Every download request goes to
  `https://huggingface.co/<repo>/resolve/<40-hex revision>/<file>`, with a revision pinned in the model catalog that
  ships inside the app (it is never fetched live). No cookies are sent, and no credentials except the user's own
  Hugging Face token for models marked "Needs account" (see below; a redirect within huggingface.co keeps it, any
  other redirect drops it). Redirects are followed only to
  `https` Hugging Face hosts (`huggingface.co`, `*.huggingface.co` and `*.hf.co`, its file CDN). Each file is hashed with SHA-256 while it
  downloads and only moves into place when its size and hash match the catalog. Every model file is checked against
  SHA-256 when downloaded and when a models folder is first used (a folder chosen in Settings, or files from an earlier
  version); re-checked if a file changes (its size or modification date differs from those recorded when it last
  matched). A file that fails is never used or silently deleted; its model shows as not installed, with Download. Nothing is
  downloaded unless the user presses Download for that model (Settings → Models, which shows its size and licence, or
  the studio's banner for a greyed-out feature); an image job never downloads anything, it only uses installed models.
  The catalog's hashes of gated files (FLUX.2 Klein 9B) were pinned without an account: Hugging Face hides their
  SHA-256 from anonymous metadata but not the Git object ID of each file's LFS pointer, which contains the SHA-256 and
  size; the hash taken from a public copy was accepted only when the pointer rebuilt from it has that exact object ID
  in the official repository at the pinned revision (`docs/superpowers/specs/2026-12-22-klein-9b.md`).
- **The Hugging Face token.** Optional; pasted by the user in Settings → General. Before it is saved it must be `hf_`
  followed by 20–200 ASCII letters and digits (surrounding whitespace trimmed), so it can't carry a line break, colon
  or control character into a header.
  - *The Save check.* One request to `https://huggingface.co/api/whoami-v2` (`Authorization: Bearer`), the only
    request that isn't a download, made only when the user presses Save, through a session that keeps no cache,
    cookies or credentials and is closed afterwards. It follows no redirect and answers no authentication challenge. A
    token Hugging Face rejects (401) is not saved. Any other answer, a redirect or no answer is treated as "couldn't
    check": the token is saved anyway ("Couldn't check the token now.") and is sent only where described below. The
    account name from the answer is kept in memory only, cut to 100 characters with control characters removed, and
    shown as plain text.
  - *Where it is kept.* Only in the Keychain, as one generic password (service `io.github.jozeta.imagen.huggingface`,
    never synchronized through iCloud). Which keychain depends on the build. A build whose signature carries an
    application identifier uses the data protection keychain, and only there does
    `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` apply (usable only while the Mac is unlocked, on this Mac only);
    saving updates the item in place, so a failed save keeps the old token. Every other build (`swift run`, ad hoc
    builds, and a Developer ID build without a provisioning profile, which is what `scripts/release.sh` makes today)
    gets `errSecMissingEntitlement` there and uses the login keychain instead: that accessibility attribute doesn't
    apply, macOS may ask for the keychain password when a rebuilt app reads an earlier build's item, and every save
    deletes the item and adds a fresh one (never an update), so the token never goes into an item someone else
    planted with a permissive access list; a failed save there leaves no token, and Settings then shows what is really
    stored. An item an earlier build left in the login keychain moves to the data protection keychain, when that one is
    usable, at the next Save or Remove; reading the token (Settings, a download) never writes, so a download's read
    can't bring a removed token back. Remove deletes the item from both keychains. The Keychain is never read at launch, only when Settings opens,
    when the studio's banner is about a model marked "Needs account", or when such a download starts, and always off
    the main thread. Saves, removals, migration and the status reads that follow them run one at a time, in order, on
    the account's serial queue; a download reads the token on its own, outside that queue, and only ever reads.
  - *Where it is sent.* Only as `Authorization: Bearer`, only on downloads of models marked "Needs account" (all of
    such a model's files, including parts it shares with public models, such as the VAE), and only to
    `https://huggingface.co` itself on the default port. A redirect keeps it only when it stays there (a cache path, a
    renamed repository) and strips it, and any cookie, for every other host, including the `*.hf.co` file CDN. Remove stops every download of such a model that is running (public models'
    downloads go on, they never carried the token). Ungated
    downloads never carry it. On such a download, a 403 from huggingface.co to the token says to accept the model's
    terms (with a button that opens `https://huggingface.co/<repo>`, the repo name checked to be `<owner>/<name>` of
    letters, digits, `-`, `_` and `.`, only when the user clicks it); a 401 to the token (revoked or expired), or any
    refusal when no token could be read, says to sign in again (with a button to Settings → General), and the account
    reads the Keychain again to show what is really stored; a refused token stays stored, and is sent again (only to
    huggingface.co) until the user saves a new one or removes it. Other gated downloads running at that moment aren't
    stopped; they fail the same way on their own. A refusal after a token was saved or removed while the download ran
    asks nothing (judged without reading the Keychain again; the cost is that a genuine refusal of the new token then
    shows the generic message until Download is pressed again), and saving or removing a token clears the "sign in
    again" prompts. A 401/403 from
    the CDN is an ordinary failed download.
  - It is never written to the settings, history, files, logs or error messages, and no description of the types
    holding it shows it.
- **imagen ↔ the image engine package** (`flux-2-swift-mlx`, pinned to an exact version). The package can download
  models itself; imagen never lets it. It is only given a model after imagen has checked that every file of it is
  installed and verified (each component's pinned revision recorded, every file the catalog's size, with the size and
  modification date recorded when its SHA-256 last matched), and it is pointed at
  imagen's own models folder and text encoder.
- **imagen ↔ the upscaler's archive.** Upscale's model (Real-ESRGAN x4plus for Core ML, ungated, BSD-3-Clause) is
  published as a zip of a `.mlpackage` folder. The zip is pinned and hashed like every other file; even so its contents
  are treated as untrusted input after that, so a mistake in the pin or the catalog can't turn into files outside the
  models folder:
  - *Before anything is written* (`ZipDirectory`): the plain zip format only (no zip64, encryption, data descriptors,
    archive comment or second disk; at most 64 entries); the central directory must end exactly at the end record,
    and the local records must lie back to back from the first byte to the directory, each agreeing with the directory
    on name (compared as bytes), flags, method (stored or deflated), CRC-32 and sizes. The only extra fields allowed, in
    either header, are the two the pinned zip carries: Info-ZIP's extended timestamp (0x5455) and Unix ids (0x7875);
    any other (zip64 sizes, a Unicode path another unpacker would use instead of the name, …) refuses the zip. Names
    are split and compared as bytes, so a combining mark after `/` or `\` can't hide a separator. Every name must be relative UTF-8 under the expected top folder, with no `..`, `.`,
    empty component or `\`; no entry may carry a link or other non-regular mode, or setuid, setgid, sticky or group/other
    write bits, from any host. The regular entries must be exactly the catalog's inner files at their sizes, and the
    sizes must be possible for the data (no zip bombs).
  - *Unpacking* is imagen's own (`ZipExtractor`; no `ditto`, no other process): it reads each listed entry's
    compressed bytes at its checked offset, inflates them with zlib, and requires the stream to end exactly at the last
    byte, the output to be exactly the entry's size and its CRC-32 to match. Files are created with `O_CREAT | O_EXCL |
    O_NOFOLLOW` at 0644 and folders at 0755, each parent opened without following links, inside a new
    `.imagen-unpack-<UUID>` folder in the component's folder; the zip's own modes and extra fields are never applied.
    Such folders, and an old tree parked as `.imagen-old-<UUID>` by a swap that didn't finish, are removed at the next
    unpack.
    `/usr/bin/ditto` was used first and dropped: it follows the local records rather than the directory, so it unpacked
    a record hidden after a deflate stream that ended early, and it ignored CRCs and overruns.
  - *After unpacking:* the tree is walked without following links (only the expected files and their folders), every
    inner file's size and SHA-256 must match the catalog, and the top folder then replaces the old one in one atomic
    swap. Any failure leaves nothing behind but the zip (which matched its own pin).
  - *The compiled model.* Core ML compiles the `.mlpackage` into `RealESRGAN-x4plus.mlmodelc` beside it the first time
    Upscale runs. The compiled copy is used again only while a sidecar (`.imagen-compiled`) records the source files'
    stamps, the macOS build and every compiled file's size and date, and they all still match; otherwise it is
    compiled again. Core ML is only ever given these local files.
- **imagen ↔ the selection model.** Click to select's model (SAM 2.1 Tiny, Apple's Core ML conversion, ungated,
  Apache-2.0) is three `.mlpackage` folders published as plain files, pinned and hashed file by file like every other
  model (no archive). Core ML compiles each package into a `.mlmodelc` beside it on first use; each compiled copy has
  its own sidecar (`.imagen-compiled-<package>`) recording the source files' stamps, the macOS build and every compiled
  file's size and date, and is compiled again when any of them changes. Each model's inputs and outputs are checked
  against the expected names, types and shapes when it loads, and outputs are read through their strides. The opened
  image and its encoding stay in memory (the encoding of the current image only) and are never written anywhere; no
  new host, nothing on the network beyond the download.
- **imagen ↔ user-chosen files.** Opened files are checked before they are decoded: symlinks are resolved, only
  regular files are read, and files over 300 MB or images over 100 megapixels are refused. Decoding is left to macOS
  (ImageIO). Results are written as new PNG files in the output folder; an existing file is never overwritten, the
  image the user opened included.

### Top risks

| Risk | Mitigation |
|---|---|
| A tampered or swapped model file (a compromised mirror, CDN or network path, or a models folder from elsewhere) | Pinned revisions and SHA-256 for every file, checked when downloaded; host allowlist for redirects; HTTPS only. Files already in a models folder are hashed when they carry no matching stamp (a folder copied without its `.imagen-complete` markers, a marker from an earlier version, or a file whose size or modification date changed). A stamp records only size and date, so a models folder from someone else that comes with forged markers matching its files is trusted without being hashed again: use only your own models folders, or remove the markers to have every file checked |
| A crafted image exploiting the image decoder | Size limits before decoding (300 MB, 100 MP), regular files only, the OS decoder (ImageIO) rather than our own parser |
| Prompts or images leaving the Mac | No telemetry, analytics or crash reporting; the only requests are model downloads, which carry no user data, and the optional token check at Save |
| The Hugging Face token leaking | Keychain only (data protection keychain with an application identifier, else the login keychain with a fresh item on every save); sent only to `https://huggingface.co` for models marked "Needs account" and its Save check; stripped on redirects to any other host; strict format check before saving; never logged or shown |
| Prompts shared by accident inside an image | Each PNG stores its prompt, style, model and seed in its metadata, so a result can be traced and made again; the README says so, for users who strip metadata before sharing |
| A crafted model archive writing outside the models folder, or more than it lists | The zip's directory and every local record checked before anything is written; imagen's own extraction of exactly the listed entries (exact bytes, size and CRC-32, fixed modes, never through a link or over a file); the unpacked tree walked and every file hashed before it is used |
| A model that doesn't fit in memory | The memory guard checks free memory against measured peaks and uses a smaller size first, then a smaller model, or stops with a message |
| Images made from someone else's photo, or of minors, that the owner doesn't want imagen used for | Content limits, always on (no setting turns them off), checked before any model loads and on every streamed Improve prompt answer: a prompt for sexual content or nudity is refused when a reference image, or the image opened for an edit, shows a face (an on-device Vision face check on a copy scaled to 0.5 megapixels); a prompt that puts minors together with sexual content or nudity is always refused. The prompt is matched by whole words and short phrases (case, accents, character width, punctuation ignored; each invisible character (a soft hyphen, zero-width space, any other control, format, private-use or unassigned character, or a blank letter such as the braille blank; never whitespace or a line break, so a line-separator character inside a word (NEL, vertical tab, form feed, line or paragraph separator) counts as a line break, not a hidden character, and text pasted from a word processor still works) is read both as nothing and as a word break, in every mix, and the stricter reading wins; combining marks are dropped; and an invisible character directly inside a word (between letters or digits, or next to a combining mark) together with a nudity word refuses the prompt outright, as for minors; full-width and other Unicode digits such as "１２" or "١٢" read as "12") against word lists in English and basic Swedish, German, French and Spanish, plus ages under 18 in digits or spelled out ("12 year old", "12yo", "12 y/o", "12yrs", "12-årig", "tolv år", "twelve-year-old", "12-jährige", "zwölf Jahre", "douze ans", "doce años"; year words are matched by stem, so "mit 12 Jahren", "12-åringen", "tolvåringarna" count, and a number word joined to any age word counts like digits do: "twelveyo", "tolvårs", "douzeans"; an age word before the number counts too: "aged 12", "ages 12 to 14", "aged between 12 and 14", "aged 30 and 12", "ages 18, 16 and 12", "aged about 12", "aged over 12", "edad de unos doce", "aged no more than 12" (quantity and comparison words such as "no", "older" or "some" end an age list only with a comma or full stop right before or after them, so "aged 25 or older, 3 poses" is allowed and "ages 18, 19 or younger 12" is not; hedge words in all five languages such as "maybe", "kanske", "vielleicht", "peut-être", "tal vez", "younger" or "more or less" never end it, and comparisons such as "under about 12", "menos de doce", "menor de doce", "moins d'onze" or "not older than 12" count), "i åldrarna 12 och 14" ("åldrar(na)" and "Altern" only with a number after them and no comma or full stop between; a list longer than 60 words counts only with an age word earlier in the same sentence, and list numbering such as "18. 19. 12" doesn't end a sentence), "at the age of 12", "im Alter von zwölf", "i åldern tolv", "edad: doce", "à l'âge de douze" (only a real compound after it makes an adult number, such as "dix-huit", "quatre-vingts" or "one hundred"; "twelve twenty-year-olds" still counts); a number under 18 joined to a second number with a year word counts whatever the second number is: "12 or 13 years old", "12-30 years old", "a 12 and a 30 year old", "doce y treinta años", "tolv- till trettioåriga", "twelve to thirtyyo", also with a hedge or comparison before or after the joiner, or a hedge alone ("12 or maybe 30 years old", "12 like or 30 years old", "12 ou près de 30 ans", "12 or younger than 30 years old", "12 maybe 30 years old", "12 omkring 30 år"; hedges are every approximate word except comparisons such as "über", "drygt" or "nearly", which with no joiner leave a count: "zwei über 30-jährige", "2 nearly 30-year-olds"; link words such as "de" or "from" are never skipped: "dos de treinta años", "8 from 20 years old"); hedges and bounds right before the year word are read through: "12 or so years old", "12ish", "twelvish", "12 more or less years old", "12 o así años", "12 ou à peu près ans", and bounds with either joiner in each language, upward or downward ("12 or more years old", "12 and downwards years old", "12 eller uppåt år", "12 oder drunter Jahre", "12 o menos años", "12 ou plus ans", "12 plus years"), each judged by its number (before another number they stay a count: "2 or more 30-year-olds"); halves are read through: "two and a half years old", "tolv och ett halvt år", "doce y medio años"). The age check fails closed: a spelled-out number under 18 counts as part of a bigger, adult one only when the two really make one number in one language, with that language's joiner and nothing but a space or hyphen between them (a round ten and 1–9 in English or French as in "twenty-one", Spanish only with "y" as in "treinta y dos", a hundred only in English, French and Spanish as in "one hundred and twelve", "cent douze", "ciento doce", French "dix-huit", "soixante-douze", "quatre-vingt-dix-sept"), so "thirty twelve-year-olds", "forty and fifteen years old", mixed languages ("vingt and twelve", "zwanzig och tolv") and plurals that read as a count ("a hundred twelve-year-olds", "twenty one-year-olds") still count as minors. Known limits: a downward bound on an adult number ("under 30", "30 or younger", "unter 30 Jahre", "menos de 30 años") is read as an adult's age, as only ages under 18 are refused; a hedge between a count and an adult age with no "or" reads as an age ("2 around 30-year-olds", failing closed); hedge and bound phrases not on the lists still pass; other languages, misspellings and leetspeak ("nud3"), and words left off the lists on purpose because they are common in another language (French "nu", German "Kind", Spanish "niña" as a bare word), and English "girl" and "boy" as bare words (common for adults; "little girl", "young boy" are on the list, as are Swedish "flicka" and "pojke"); a number followed by a bare year word ("12 years", "tolv år", "zwölf Jahre") counts as an age even when it is a length of time (only "ago" forms with nothing saying it is an age and no punctuation inside are let through: "12 years ago", "för tolv år sedan", "vor 12 Jahren", "il y a douze ans", "hace doce años"; "tolv år sedan", "12 years, ago", "vor 12 years old" or "12 years old ago" still count), which refuses some harmless prompts that also have a nudity word; spellings not on these lists, such as German halves written as one word ("zweieinhalb Jahre"), ages written as Roman numerals or with a misspelled number word. Also not caught: "a hundred twelve year old girls" with no joiner reads as the adult number 112, and Spanish "hace N años" is always read as "N years ago", though it can also mean "turns N". While Improve streams, a last word with nothing after it yet (it may be unfinished) and a number and year word at the very end of the text so far are held back (not shown) until the next words arrive; the final answer is always checked whole; hedge and comparison words that aren't on the lists end the walk back from a number to its age word, and the lists can't be complete; small faces in large group photos can go unseen by the face check |
| Uncensored images of a real person or of minors (Settings → General → Uncensored content) | Off by default; turning it on asks the user to confirm they are 18 or older and that it is for fictional adults. Uncensored styles make images from a description only: the studio sends no reference or opened image with them, the edits never take an Uncensored style, and the job runner refuses an Uncensored style with any image input before anything loads, so no one's photo can be made explicit. The content limits stay on, and an Uncensored style counts as sexual context by itself: any word for a minor, an age under 18 or a hidden character in the prompt is refused even without a sexual word (in the prompt and in every Improve answer), and so are words the ordinary lists leave out because they often mean adults ("girl", "boy", "daughter", "student", "Mädchen", "fille", "chica" and others in the five languages). The Uncensored presets describe adults over 25, name no people, and come before the user's text, so a prompt longer than the model's 512-token limit loses its own end, never the age. Known limit: the finished image is not checked (the owner's decision); the limits judge the prompt only |
| Reference images kept on disk | A copy of each reference image (PNG, at most 0.5 megapixels) is kept in `~/Library/Application Support/imagen/references/` so "Use again" works; it is deleted when its history item goes (removed, or dropped as the history passes its limit). Nothing leaves the Mac |
| A forged or corrupt history or settings file | History that can't be read is moved aside and starts empty; a stored folder that isn't an absolute path, or a stored tier that can't be read, is ignored (the tier falls back to Automatic) |

Out of scope: an attacker who can already write to the user's files. Installed model files are checked by revision
and by a stamp (each file's size and modification date when its SHA-256 last matched) when they are loaded, not hashed
again, so someone with write access to the models folder could replace a file with one of the same size and set its
date back. Such an attacker could change the app itself as well. The FLUX package picks the files it loads by what a model
folder holds (it merges every weights file of the model's name, prefers some names over the checked file, and loads a
`mlx-prequantized/` export or a `vae/` subfolder in place of the checked weights), so imagen refuses a model whose
folder holds anything the catalog doesn't list, other than its own two marker files, partial downloads and the plain files macOS writes itself
(`.DS_Store`, `._*`), takes no links in place of listed files or folders, and
names the entry to remove. The Z-Image package (Uncensored styles) loads every `*.safetensors` file in a model folder, so
imagen also refuses an AppleDouble `._*.safetensors` file anywhere in Z-Image's folders, found with a directory walk
that sees such names (Foundation's own listings hide them).
