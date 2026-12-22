# Adult extras, part 1: blur, characters, details, more like this

Status: owner picked features 2, 5, 6, 7 (and 9, 10, 11 later) from the Adult content research on 2026-12-22 and
said "continue" to the split: these four first; 10 (editing imagen-made Adult images) and 9 (Z-Image base with
negative prompts) next; 11 (pose control) parked until the owner lifts the "don't port model pipelines" rule.

## Why

Adult content makes good single images but has no privacy in the history, no way to keep a fictional character's
look, no help writing scene details, and no quick "again, but different". Research: none of the local apps opened
(Draw Things, Mochi, DiffusionBee, Fooocus, InvokeAI) blurs or hides adult thumbnails; hosted generators lead with
pickers and saved characters; every competitor has variations (`PRODUCT_RESEARCH_AND_FEATURE_ROADMAP.md`).

## Design (calls are mine unless marked)

- **Blurred Adult thumbnails.** A history item whose style is Adult shows blurred with an eye-slash mark in the
  strip until clicked; clicking shows it (as today) and unblurs that thumbnail for the session (never saved).
  Settings → General → Adult content gets "Blur Adult thumbnails", on by default (`AppSettings.blurAdultThumbnails`).
  The accessibility label is unchanged; the canvas shows the clicked image unblurred.
- **Characters.** `SavedCharacter` = id, name (1–40 characters), description (1–500). Up to 50, kept in the app's
  defaults as JSON (`AppSettings.characters`; a value that can't be read is an empty list). No seed: a seed would
  also freeze pose and framing. A Characters menu beside the Style menu (only with an Adult style) lists them;
  choosing one puts its description at the start of the prompt ("<description>, <prompt>"), visible and editable.
  "New Character…" and "Edit Characters…" open a sheet. Saving runs `ContentLimits.check(sexualContext: true)` on
  name + description and refuses with the limits' message; the job checks the prompt again as always.
- **Details.** A Details menu (only with an Adult style) with Outfit, Setting, Lighting and Framing lists of short
  phrases (`PromptDetails`); choosing one appends ", <phrase>" (or the phrase to an empty prompt). No age, body-size,
  school or child words: a test runs every phrase through the limits with `sexualContext: true` and a banned-word list.
- **More like this.** The history menu's "More like this" for a Generate Image item without references: puts its
  settings back (Use again) and starts Create at once with a new random seed. Greyed while anything runs.

Not in scope: seeds in characters, user-imported LoRAs, any image input with Adult styles (DO NOT BUILD list).
