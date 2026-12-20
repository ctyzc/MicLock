#!/bin/bash
# Removes MicLock and turns every microphone back on.
set -euo pipefail

APP="$HOME/Applications/MicLock.app"

if pgrep -x MicLock >/dev/null; then
  echo "==> Quitting MicLock (microphones are restored)"
  pkill -x MicLock; sleep 1
fi
if [ -d "$APP" ]; then
  "$APP/Contents/MacOS/MicLock" --login-off >/dev/null 2>&1 || true
  rm -rf "$APP"
fi
defaults delete local.miclock 2>/dev/null || true
rm -f "$HOME/Library/Preferences/local.miclock.plist"
echo "MicLock removed."
