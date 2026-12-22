#!/usr/bin/env bash
# Packages imagen as release/imagen.app and release/imagen-<version>.dmg.
#
#   scripts/release.sh --dry-run
#       Builds, assembles and ad-hoc signs the app, builds an unsigned DMG and checks both. No credentials; no
#       network once the pinned packages are fetched (a clean checkout's `swift build` downloads them).
#   scripts/release.sh --identity "Developer ID Application: <Name> (<TEAMID>)" --notary-profile <profile>
#       The same, signed with the Developer ID, notarized and stapled (app and DMG). The notary profile is created
#       once with `xcrun notarytool store-credentials <profile>`; neither value is stored in the repo.
#
# Network: `swift build` fetches the pinned packages on a clean checkout. The signed release also contacts Apple:
# `codesign --timestamp` (the timestamp server) and `notarytool`.
#
# Test hook: IMAGEN_RELEASE_FAIL_AFTER_MOUNT=1 makes the run fail right after the DMG is attached, to prove the
# cleanup detaches it and removes the scratch folder.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
release_dir="$root/release"
app="$release_dir/imagen.app"
entitlements="$root/Resources/imagen.entitlements"

usage() {
    cat >&2 <<'USAGE'
usage: scripts/release.sh --dry-run
       scripts/release.sh --identity "Developer ID Application: <Name> (<TEAMID>)" --notary-profile <profile>
USAGE
    exit 2
}

fail() {
    echo "release: $*" >&2
    exit 1
}

step() {
    echo "==> $*"
}

dry_run=false
identity=""
notary_profile=""
while (($# > 0)); do
    case "$1" in
        --dry-run) dry_run=true ;;
        --identity) (($# > 1)) || usage; identity="$2"; shift ;;
        --notary-profile) (($# > 1)) || usage; notary_profile="$2"; shift ;;
        -h | --help) usage ;;
        *) echo "release: unknown argument: $1" >&2; usage ;;
    esac
    shift
done

if $dry_run; then
    [[ -z "$identity" && -z "$notary_profile" ]] || fail "--dry-run takes no --identity or --notary-profile"
else
    [[ -n "$identity" ]] || fail "missing --identity \"Developer ID Application: <Name> (<TEAMID>)\" (or use --dry-run)"
    [[ -n "$notary_profile" ]] || fail "missing --notary-profile <profile> (create it once with: xcrun notarytool store-credentials <profile>)"
    # Lists certificate names only.
    # Captured first: `grep -q` exiting early would SIGPIPE the writer, which fails under pipefail.
    identities="$(security find-identity -v -p codesigning)"
    grep -qF -- "$identity" <<<"$identities" \
        || fail "no valid code signing identity named \"$identity\" in the keychain"
fi

version="$(tr -d '[:space:]' <"$root/VERSION")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "VERSION is not x.y.z: '$version'"
dmg="$release_dir/imagen-$version.dmg"

# The physical path (/private/var/…), as `mount` and hdiutil report it.
scratch="$(cd "$(mktemp -d)" && pwd -P)"
mount_point="$scratch/mount"
cleanup() {
    if [[ -d "$mount_point" ]]; then
        hdiutil detach "$mount_point" -quiet 2>/dev/null || hdiutil detach "$mount_point" -force -quiet 2>/dev/null || true
    fi
    rm -rf "$scratch"
}
trap cleanup EXIT

# --- Build ----------------------------------------------------------------------------------------------------------

step "Building imagen $version (release)"
cd "$root"
swift build -c release --product Imagen
bin_dir="$(swift build -c release --show-bin-path)"
[[ -x "$bin_dir/Imagen" ]] || fail "no release binary at $bin_dir/Imagen"
[[ -f "$bin_dir/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib" ]] \
    || fail "MLX shaders missing: $bin_dir/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"

# --- Assemble -------------------------------------------------------------------------------------------------------

step "Assembling $app"
rm -rf "$app" "$dmg"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
binary="$app/Contents/MacOS/imagen"
cp "$bin_dir/Imagen" "$binary"
# Swift libraries newer than macOS 15 (e.g. libswiftCompatibilitySpan) are linked through @rpath and not in the OS
# there: ship them in Contents/Frameworks. Drop the build machine's toolchain rpaths, which don't exist elsewhere.
mkdir -p "$app/Contents/Frameworks"
xcrun swift-stdlib-tool --copy --scan-executable "$binary" --platform macosx --destination "$app/Contents/Frameworks"
# The toolchain's copies are universal; keep only the binary's architecture when it has just one. A library that
# already has a single architecture is left alone.
if [[ "$(lipo -archs "$binary")" == arm64 ]]; then
    for library in "$app"/Contents/Frameworks/*.dylib; do
        [[ -e "$library" ]] || continue
        read -ra archs <<<"$(lipo -archs "$library")"
        if (( ${#archs[@]} > 1 )); then
            lipo "$library" -thin arm64 -output "$library"
        fi
    done
fi
rmdir "$app/Contents/Frameworks" 2>/dev/null || true  # nothing to ship
install_name_tool -add_rpath @executable_path/../Frameworks "$binary"
while read -r rpath; do
    install_name_tool -delete_rpath "$rpath" "$binary"
done < <(otool -l "$binary" | awk '/cmd LC_RPATH/ { getline; getline; print $2 }' | grep '^/' | grep -vx /usr/lib/swift || true)
cp "$root/Resources/Info.plist" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion $version" \
    "$app/Contents/Info.plist"
printf 'APPL????' >"$app/Contents/PkgInfo"
cp "$root/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
# GPL-3.0 §4: the licence text travels with every copy, in the app and beside it in the DMG.
cp "$root/LICENSE" "$app/Contents/Resources/LICENSE"
# SwiftPM's resource bundles (the bundled VERSION and model catalog, MLX's shaders, the packages' own resources).
# Bundle.module and MLX both look in Contents/Resources of an app.
resource_bundles=()
for bundle in "$bin_dir"/*.bundle; do
    ditto "$bundle" "$app/Contents/Resources/$(basename "$bundle")"
    resource_bundles+=("$app/Contents/Resources/$(basename "$bundle")")
done
((${#resource_bundles[@]} > 0)) || fail "no resource bundles in $bin_dir"

# --- Sign -----------------------------------------------------------------------------------------------------------

# Inner items first, then the app. The hardened runtime is on in the dry run too, so its checks mean something.
if $dry_run; then
    step "Signing ad hoc (dry run)"
    sign=(codesign --force --options runtime --timestamp=none --sign -)
else
    step "Signing with $identity"
    sign=(codesign --force --options runtime --timestamp --sign "$identity")
fi
for item in "$app"/Contents/Frameworks/*.dylib "${resource_bundles[@]}"; do
    [[ -e "$item" ]] && "${sign[@]}" "$item"
done
"${sign[@]}" --entitlements "$entitlements" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

# --- Check the app (before anything goes to Apple) --------------------------------------------------------------------

step "Checking the app"
plist="$app/Contents/Info.plist"
expect_key() {
    local actual
    actual="$(/usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null)" || fail "Info.plist has no $1"
    [[ "$actual" == "$2" ]] || fail "Info.plist $1 is '$actual', expected '$2'"
}
expect_key CFBundleShortVersionString "$version"
expect_key CFBundleVersion "$version"
expect_key CFBundleName imagen
expect_key CFBundleDisplayName imagen
expect_key CFBundleExecutable imagen
expect_key CFBundleIdentifier io.github.jozeta.imagen
expect_key LSMinimumSystemVersion 15.0
expect_key LSApplicationCategoryType public.app-category.graphics-design
expect_key NSHumanReadableCopyright "Copyright © 2026 Johan Zetterström. GPL-3.0-or-later."
expect_key CFBundleDocumentTypes:0:LSItemContentTypes:0 public.image
expect_key CFBundleDocumentTypes:0:CFBundleTypeRole Viewer
expect_key CFBundleDocumentTypes:0:LSHandlerRank Alternate

# Every @rpath library the binary links must be in the app, or it won't launch on a Mac without these Swift libraries.
while read -r library; do
    [[ -f "$app/Contents/Frameworks/${library#@rpath/}" ]] || fail "$library is linked but not in Contents/Frameworks"
done < <(otool -L "$binary" | awk 'NR > 1 && $1 ~ /^@rpath\// { print $1 }')
# Captured first: `grep -q` exiting early would SIGPIPE `otool`, which fails under pipefail.
load_commands="$(otool -l "$binary")"
grep -q "path @executable_path/../Frameworks " <<<"$load_commands" || fail "the binary has no rpath to Contents/Frameworks"
absolute_rpaths="$(awk '/cmd LC_RPATH/ { getline; getline; print $2 }' <<<"$load_commands" | grep '^/' || true)"
build_rpaths="$(grep -vx /usr/lib/swift <<<"$absolute_rpaths" || true)"
if [[ -n "$build_rpaths" ]]; then
    fail "the binary still has a build machine rpath"
fi

version_line="$("$app/Contents/MacOS/imagen" --version)"
[[ "$version_line" == "imagen $version" ]] || fail "--version printed '$version_line', expected 'imagen $version'"

# Run the GPU check from a copy outside the repo, from that folder, so MLX can only find the shaders in the app.
ditto "$app" "$scratch/check/imagen.app"
self_check="$(cd "$scratch/check" && ./imagen.app/Contents/MacOS/imagen --self-check)" \
    || fail "--self-check failed: MLX could not run from the packaged app"
[[ "$self_check" == "mlx ok" ]] || fail "--self-check printed '$self_check', expected 'mlx ok'"

if ! $dry_run; then
    step "Notarizing the app"
    ditto -c -k --keepParent "$app" "$scratch/imagen.zip"
    xcrun notarytool submit "$scratch/imagen.zip" --keychain-profile "$notary_profile" --wait
    xcrun stapler staple "$app"
    spctl -a -vv "$app"
fi

# --- DMG ------------------------------------------------------------------------------------------------------------

step "Building $dmg"
staging="$scratch/dmg"
mkdir "$staging"
ditto "$app" "$staging/imagen.app"
ln -s /Applications "$staging/Applications"
cp "$root/LICENSE" "$staging/LICENSE"
hdiutil create -quiet -volname "imagen $version" -srcfolder "$staging" -fs HFS+ -format UDZO -ov "$dmg"

if ! $dry_run; then
    step "Signing and notarizing the DMG"
    codesign --force --timestamp --sign "$identity" "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile "$notary_profile" --wait
    xcrun stapler staple "$dmg"
    spctl -a -vv -t open --context context:primary-signature "$dmg"
fi

step "Checking the DMG"
mkdir "$mount_point"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount_point" "$dmg"
[[ "${IMAGEN_RELEASE_FAIL_AFTER_MOUNT:-}" != 1 ]] || fail "IMAGEN_RELEASE_FAIL_AFTER_MOUNT is set: failing with the DMG attached"
[[ -x "$mount_point/imagen.app/Contents/MacOS/imagen" ]] || fail "the DMG has no imagen.app"
[[ -L "$mount_point/Applications" && "$(readlink "$mount_point/Applications")" == /Applications ]] \
    || fail "the DMG has no Applications link"
cmp -s "$mount_point/LICENSE" "$root/LICENSE" || fail "the DMG has no copy of LICENSE"
cmp -s "$mount_point/imagen.app/Contents/Resources/LICENSE" "$root/LICENSE" || fail "the app has no copy of LICENSE"
hdiutil detach -quiet "$mount_point"

echo
echo "imagen $version: $app"
echo "                $dmg"
if $dry_run; then
    echo "Dry run: signed ad hoc, not notarized. Not for distribution."
fi
