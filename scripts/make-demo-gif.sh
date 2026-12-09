#!/usr/bin/env bash
# Renders the README's demo GIF to Support/demo.gif (Support/demo-dark.gif with "dark").
#
# The frames come from a debug build's hidden `demo` mode: the real popover with made-up sounds
# and checklist, drawn offscreen. It runs under its own name with a scratch data folder, so your
# library, checklist and timer are never touched, and it needs no screen recording permission.
# Needs ffmpeg (brew install ffmpeg).
set -euo pipefail
cd "$(dirname "$0")/.."

APPEARANCE="${1:-light}"
OUT="Support/demo.gif"
[[ "$APPEARANCE" == "dark" ]] && OUT="Support/demo-dark.gif"

command -v ffmpeg >/dev/null || { echo "Needs ffmpeg: brew install ffmpeg" >&2; exit 1; }

swift build --product Seseragi
BIN_DIR="$(swift build --show-bin-path)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# Its own executable name gives it its own settings domain.
cp "$BIN_DIR/Seseragi" "$WORK/SeseragiDemo"
mkdir -p "$WORK/data" "$WORK/frames"

SESERAGI_DATA_DIR="$WORK/data" "$WORK/SeseragiDemo" demo "$WORK/frames" "$APPEARANCE"

# Frames are 2x; scale down for a crisp 1x GIF. One palette for the whole clip, and only the
# changed rectangle is re-dithered per frame, which keeps text steady and the file small.
ffmpeg -loglevel error -y -framerate 12 -i "$WORK/frames/%04d.png" \
  -vf "scale=880:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=full[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
  -loop 0 "$OUT"

echo "Wrote $OUT ($(du -h "$OUT" | cut -f1 | xargs), $(ls "$WORK/frames" | wc -l | xargs) frames)"
