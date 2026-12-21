# Changelog

All notable changes to imagen are listed here, newest first.

## Unreleased

- Settings (Command-comma): output folder, models folder, dark or light theme, and this Mac's memory and tier.
  Changes apply to the next image.
- Models on disk: see each downloaded model's size and delete it (after asking).
- About imagen: the version, that images are for non-commercial use, and the licences of imagen and each installed
  model.
- `--version` prints the version and quits.
- Undo stays available while typing in a text field.
- Fixed a crash when the models folder is under `/private` and a model's folder doesn't exist yet.
- Create images from a description with five profiles (Photo, Cartoon, Manga/Anime, Art, Text).
- Images are generated on this Mac with FLUX.2 Klein 4B (MLX).
- Edit an opened image: brush over something to replace or remove it, or describe a change.
- Open images with Command-O, by dropping them on the canvas, from the history ("Edit this"), from Finder
  ("Open With") or from the command line (`swift run Imagen <path>`).
- Design for the first version: profiles, automatic model setup, text to image, Replace, Remove
  and Edit by instruction (docs/superpowers/specs/2026-12-21-imagen-design.md). README describes the
  planned features, requirements and settings.

## 0.1.0 (2026-12-21)

- Project created.
