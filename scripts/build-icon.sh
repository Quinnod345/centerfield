#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
mkdir -p "$staging/AppIcon.iconset" Resources
for points in 16 32 128 256 512; do
    rsvg-convert -w "$points" assets/icon.svg -o "$staging/AppIcon.iconset/icon_$points""x$points.png"
    rsvg-convert -w "$((points * 2))" assets/icon.svg -o "$staging/AppIcon.iconset/icon_$points""x$points@2x.png"
done
iconutil -c icns "$staging/AppIcon.iconset" -o Resources/AppIcon.icns
