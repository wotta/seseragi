#!/usr/bin/env bash
# Builds build/Seseragi.app. With --install, also copies it to /Applications and launches it.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Seseragi
BIN_DIR="$(swift build -c release --show-bin-path)"
APP="build/Seseragi.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Seseragi" "$APP/Contents/MacOS/Seseragi"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# For `seseragi skill install`, which must work without this repository.
cp ../../skills/seseragi/SKILL.md "$APP/Contents/Resources/SKILL.md"
# Sign with a real identity when there is one: macOS ties permissions such as Full Disk Access
# to the signature, and an ad-hoc signature changes with every build. Override with SIGN_IDENTITY.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ { print $2; exit }')}"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed: ${IDENTITY:-ad-hoc})"

if [[ "${1:-}" == "--install" ]]; then
  BINARY=/Applications/Seseragi.app/Contents/MacOS/Seseragi
  SKILLS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills"
  # Before 0.3 the app was called SoundFocus. Quit and replace it; on first launch Seseragi moves
  # its library and settings over, so the old copy must be gone by then.
  for name in Seseragi SoundFocus; do
    pkill -x "$name" 2>/dev/null || true
    for _ in {1..25}; do pgrep -x "$name" >/dev/null || break; sleep 0.2; done
  done
  rm -rf /Applications/Seseragi.app /Applications/SoundFocus.app
  cp -R "$APP" /Applications/
  open /Applications/Seseragi.app
  echo "Installed /Applications/Seseragi.app"
  # `seseragi todo` edits the focus checklist from the shell, for scripts and agents.
  if [[ -d "$HOME/.local/bin" ]]; then
    ln -sf "$BINARY" "$HOME/.local/bin/seseragi"
    echo "Linked ~/.local/bin/seseragi (try: seseragi todo help)"
    # Keep the old command working for scripts that still use it.
    if [[ -L "$HOME/.local/bin/soundfocus" ]]; then
      ln -sf "$BINARY" "$HOME/.local/bin/soundfocus"
    fi
  fi
  # Keep an installed Claude Code skill in step with this build, and replace the old one.
  if [[ -f "$SKILLS/seseragi/SKILL.md" || -f "$SKILLS/soundfocus/SKILL.md" ]]; then
    "$BINARY" skill install
    if [[ -f "$SKILLS/soundfocus/SKILL.md" ]]; then
      rm "$SKILLS/soundfocus/SKILL.md"
      rmdir "$SKILLS/soundfocus" 2>/dev/null || true
      echo "Removed the old soundfocus skill"
    fi
  fi
fi
