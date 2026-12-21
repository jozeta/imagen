# Changelog

All notable changes to imagen are listed here, newest first.

## Unreleased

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

## 0.1.0 (2026-12-21)

- Project created.
