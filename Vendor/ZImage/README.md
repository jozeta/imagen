# ZImage (vendored)

The generator core of [xocialize/z-image-swift](https://github.com/xocialize/z-image-swift) (MIT, see `LICENSE`), a
Swift MLX port of Tongyi-MAI's Z-Image (Apache-2.0), at revision `f7c22ed92ac4e35dab0f9c110812f2dfa981150f`.

`Sources/ZImage` is copied unchanged. `Package.swift` is imagen's own: it lowers the platform from macOS 26 to 15
(the core uses no newer API; it builds against the macOS 15 deployment target) and lists only the dependencies the
core imports. The upstream engine wrapper, CLI and tests are not included.

To update: copy `Sources/ZImage` from a newer revision, update the revision here and in `Package.swift`'s comment,
and rebuild.
