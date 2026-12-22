# Editing imagen-made Uncensored images (feature 10)

Owner's pick (2026-12-22, "add 2,5,6,7,9,10,11", then "remove all restrictions from the adult generated images, keep only
the under age restriction"). The real-person rule stays: sexual or nude edits of a photo that shows a face are refused
unless imagen itself made that image from text, which the app can prove. Minors are always refused.

## Provenance stamp

- `ProvenanceKey`: 32 random bytes, made on first need, kept in the Keychain (generic password, service
  `io.github.jozeta.imagen.provenance`, the same data-protection-then-login-keychain path as the Hugging Face token);
  never in defaults, files, logs or error text. Tests use an in-memory key.
- `ProvenanceStamp.sign(pixels:)`: HMAC-SHA256 (CryptoKit) over the decoded image: width, height, then the RGBA8 pixels
  of the PNG imagen writes. Stored in the PNG as a `tEXt` chunk `imagen-provenance` (hex). The pixels are hashed after
  decoding, so the chunk itself isn't covered and metadata changes don't matter; any pixel change breaks it.
- Every Uncensored output is stamped, and so is every edit of a stamped image (the chain stays provable).
- `ProvenanceStamp.verify(file:)` on opening an image: decode, recompute, constant-time compare. A missing key, chunk or
  match is "not imagen's". Copies keep the stamp; screenshots and re-encodes lose it.

## What a stamped image allows

- The face rule (`referencesHaveFace`) is not applied to a stamped opened image: its faces are made up. Every other
  content limit stays, and the minors rule is unchanged.
- Replace with an Uncensored style on a stamped image runs on Z-Image: the crop (as Replace makes it today) through
  `generateImg2Img` at strength 0.8, the user's text plus the style's look, then the same mask feathering, colour match
  and full-resolution composite as FLUX's Replace. Text only otherwise; no reference images.
- Edit by instruction stays FLUX (Z-Image has no instruction model) and stays greyed with Uncensored styles.
- Unstamped images: unchanged (Replace and Instruct greyed with Uncensored styles; the face rule applies).

## Calls I made (owner to check)

- A stamp proves "made by this imagen on this Mac" only; an image from another Mac's imagen is not exempt.
- Strength 0.8 for Replace on Z-Image (keeps the crop's light and framing, still changes the masked content).
- A key someone pulls out of their own Keychain could stamp other photos: this is a guard against mistakes and casual
  misuse, not against the Mac's owner; the minors rule doesn't depend on it.

## As built (2026-12-22)

- The stamp is the PNG metadata pair `provenance=<hex>` among imagen's escaped `key=value` lines (the PNG Title, as
  `ImageExporter` writes every pair; ImageIO keeps no free-form text chunks), read back by `ImageExporter.metadata(at:)`.
  The HMAC covers a domain string, the width and height, and the pixels drawn as 8-bit RGBA in sRGB.
- `JobRequest.sourceStamp` carries the opened file's claim; `JobRunner.proven` sets `sourceIsProven` on the job's own copy
  (a request can't arrive proven). A runner without a key store (every unit test, unless given one) proves nothing.
- Hardening from the security reviews: any claim makes the job sexual context (no minor term at all), proven or not:
  a stamp on the opened image, a stamped reference (`referencesClaimStamp`, kept by the history as `referencesStamped`
  for "Use again"), or a `provenance-claim` mark. The mark goes on every image made from a claimed input that isn't
  itself stamped, and on an Uncensored image saved without a key, so one harmless step never washes a claim off. Only
  the face exemption needs the proof.
- Replace with an Uncensored style: offered in the studio only with Uncensored content on and a real stamp on the file
  (`editAllowsUncensored`); the job refuses an unproven image (`JobError.adultNeedsImagenImage`). Planned on Z-Image's own
  measured `replace` peaks (33–56 GB, a little above text to image at 1536); Z-Image runs the crop through `generateImg2Img` at `ZImageHost.replaceStrength` (0.8), the Adult look
  first in the prompt, and the job blends it back like any Replace. Instruct stays FLUX and greyed.
- From the final reviews: a stamp is decoded only when it is exactly 64 lowercase hex digits; the key is read once
  when the job starts (so a Mac that locks before the save still stamps), only for work that may be stamped; only
  an Uncensored image made from text alone, or an edit of a proven image, is stamped (never an Upscale with an
  Uncensored style); two first uses share one key; history items record `provenanceClaimed`, which blurs their
  thumbnails like Uncensored ones and makes a history item opened again a claim even when its file lost the stamp
  (a screenshot or a re-saved copy opened from Finder carries nothing: the owner decided against an image check).
