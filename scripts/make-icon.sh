#!/usr/bin/env bash
# Regenerates the placeholder app icon, Resources/AppIcon.icns, from scripts/draw-icon.swift.
# Uses only macOS tools (swift, sips, iconutil); no downloaded artwork.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

swift "$root/scripts/draw-icon.swift" "$work/icon-1024.png"

iconset="$work/AppIcon.iconset"
mkdir "$iconset"
for side in 16 32 128 256 512; do
    sips -z "$side" "$side" "$work/icon-1024.png" --out "$iconset/icon_${side}x${side}.png" >/dev/null
    double=$((side * 2))
    sips -z "$double" "$double" "$work/icon-1024.png" --out "$iconset/icon_${side}x${side}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$root/Resources/AppIcon.icns"
echo "Wrote $root/Resources/AppIcon.icns"
