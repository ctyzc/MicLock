#!/bin/bash
# MicLock installer: menu bar app that mutes every microphone (⌥M) with push-to-talk (hold ⌥R).
set -euo pipefail

REPO="ctyzc/MicLock"
APP="$HOME/Applications/MicLock.app"

[ "$(uname)" = "Darwin" ] || { echo "macOS only." >&2; exit 1; }
MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
[ "$MAJOR" -ge 13 ] || { echo "MicLock needs macOS 13 or newer." >&2; exit 1; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

echo "==> Downloading MicLock"
curl -fsSL "https://github.com/$REPO/releases/latest/download/MicLock.zip" -o "$TMP/MicLock.zip"
/usr/bin/ditto -x -k "$TMP/MicLock.zip" "$TMP"

echo "==> Installing to $APP"
pkill -x MicLock 2>/dev/null && sleep 1 || true   # a running copy restores the mics as it quits
mkdir -p "$HOME/Applications"
rm -rf "$APP"
mv "$TMP/MicLock.app" "$APP"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

echo "==> Starting at login"
"$APP/Contents/MacOS/MicLock" --login-on >/dev/null || echo "   (couldn't turn on start at login — use the menu item instead)"

open "$APP"
echo "Done. Microphones are muted: ⌥M toggles them, hold ⌥R to talk. Settings are in the menu bar icon."
