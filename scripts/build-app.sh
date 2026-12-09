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
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# For `soundfocus skill install`, which must work without this repository.
cp skills/soundfocus/SKILL.md "$APP/Contents/Resources/SKILL.md"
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
  # `soundfocus todo` edits the focus checklist from the shell, for scripts and agents.
  if [[ -d "$HOME/.local/bin" ]]; then
    ln -sf /Applications/SoundFocus.app/Contents/MacOS/SoundFocus "$HOME/.local/bin/soundfocus"
    echo "Linked ~/.local/bin/soundfocus (try: soundfocus todo help)"
  fi
  # Keep an installed Claude Code skill in step with this build.
  if [[ -f "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills/soundfocus/SKILL.md" ]]; then
    /Applications/SoundFocus.app/Contents/MacOS/SoundFocus skill install
  fi
fi
