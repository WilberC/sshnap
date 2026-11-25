#!/bin/bash
# Installs SSHNap: builds it if needed, copies SSHNap.app to /Applications
# (or ~/Applications when /Applications is not writable), launches it once and
# prints a short manual test checklist.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/SSHNap.app"
BINARY="$APP/Contents/MacOS/SSHNap"

if [ ! -x "$BINARY" ]; then
    ./build.sh
else
    NEWER=$(find main.swift SSHNapPort.swift SSHNapState.swift Info.plist build.sh \
        -newer "$BINARY" -print -quit)
    if [ -n "$NEWER" ]; then
        ./build.sh
    fi
fi

if [ -w /Applications ]; then
    DEST="/Applications/SSHNap.app"
else
    mkdir -p "$HOME/Applications"
    DEST="$HOME/Applications/SSHNap.app"
fi

rm -rf "$DEST"
ditto "$APP" "$DEST"
echo "Installed: $DEST"

open "$DEST"

cat <<'CHECKLIST'

First run: look for the SSH glyph in the menu bar (no Dock icon).

Manual test checklist:
  1. Open the menu. The status line must say "OFF" or "ON — port 22".
  2. Click "Enable SSH" and approve the macOS administrator dialog.
     The status line must switch to "ON — port 22".
  3. From another machine: ssh <your-mac-user>@<this-mac> still works,
     or locally: nc -z localhost 22  (exit 0 means something is listening).
  4. Port… > 22953, approve the dialog. The status line must read
     "ON — port 22953"; nc -z localhost 22 now fails and
     nc -z localhost 22953 succeeds.
  5. Port… > Default (22) restores port 22.
  6. Click "Disable SSH", approve the dialog. The status line must say "OFF"
     and nc -z localhost 22 must fail.
  7. Reboot. The state you left (on/off, port) must be the state you get back.

Values are logged to ~/Library/Logs/SSHNap.log if something looks wrong.
CHECKLIST
