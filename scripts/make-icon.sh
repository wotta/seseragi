#!/bin/bash
# Rebuilds Support/AppIcon.icns from Support/Logo/icon.svg. Run it after changing the icon.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"

swiftc -O scripts/render-svg.swift -o "$WORK/render-svg"
for size in 16 32 128 256 512; do
  "$WORK/render-svg" Support/Logo/icon.svg "$SET/icon_${size}x${size}.png" "$size"
  "$WORK/render-svg" Support/Logo/icon.svg "$SET/icon_${size}x${size}@2x.png" "$((size * 2))"
done
iconutil -c icns "$SET" -o Support/AppIcon.icns
echo "Wrote Support/AppIcon.icns"
