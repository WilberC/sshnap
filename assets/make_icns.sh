#!/bin/bash
# Regenerates assets/icon_1024.png and assets/AppIcon.icns from gen_icon.swift.
set -euo pipefail
cd "$(dirname "$0")"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

swift gen_icon.swift "$TMP/raw.png"
# lockFocus renders at the screen scale; normalise to exactly 1024x1024.
sips -z 1024 1024 "$TMP/raw.png" --out icon_1024.png >/dev/null

SET="$TMP/AppIcon.iconset"
mkdir -p "$SET"
for size in 16 32 128 256 512; do
    sips -z $size $size icon_1024.png --out "$SET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z $double $double icon_1024.png --out "$SET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o AppIcon.icns
echo "written AppIcon.icns"
