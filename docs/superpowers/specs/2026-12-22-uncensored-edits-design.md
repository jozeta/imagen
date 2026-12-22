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
