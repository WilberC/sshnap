#!/bin/bash
# Builds build/SSHNap.app: a menu bar app (no Dock icon, LSUIElement) from three
# Swift files with the Command Line Tools. No Xcode project, no package manager.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/SSHNap.app"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp main.swift SSHNapPort.swift SSHNapState.swift TouchIDHelper.swift "$APP/Contents/Resources/"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

swiftc -O -o "$APP/Contents/MacOS/SSHNap" \
    main.swift SSHNapPort.swift SSHNapState.swift TouchIDHelper.swift

# Ad-hoc signature: the app is built locally, so there is no Developer ID.
codesign --force --sign - "$APP"

echo "Built: $APP"
