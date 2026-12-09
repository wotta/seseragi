#!/usr/bin/env bash
# Builds build/SoundFocus.app. With --install, also copies it to /Applications and launches it.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product SoundFocus
BIN_DIR="$(swift build -c release --show-bin-path)"
APP="build/SoundFocus.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/SoundFocus" "$APP/Contents/MacOS/SoundFocus"
cp Support/Info.plist "$APP/Contents/Info.plist"
# Sign with a real identity when there is one: macOS ties permissions such as Full Disk Access
# to the signature, and an ad-hoc signature changes with every build. Override with SIGN_IDENTITY.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ { print $2; exit }')}"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed: ${IDENTITY:-ad-hoc})"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x SoundFocus 2>/dev/null || true
  rm -rf /Applications/SoundFocus.app
  cp -R "$APP" /Applications/
  open /Applications/SoundFocus.app
  echo "Installed /Applications/SoundFocus.app"
fi
