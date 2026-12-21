#!/bin/zsh
# Builds JustDive.app (release) into ./build. Usage: scripts/build-app.sh [--debug]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=release
[[ "${1:-}" == "--debug" ]] && CONFIG=debug
swift build -c $CONFIG --product JustDive
BIN="$(swift build -c $CONFIG --show-bin-path)/JustDive"
APP=build/JustDive.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/JustDive"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ ! -f build/AppIcon.icns ]]; then
  swiftc -O scripts/make-icon.swift -o build/make-icon
  build/make-icon build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# A stable local identity keeps macOS permissions and Keychain access across rebuilds.
# Falls back to ad-hoc signing (permissions reset on every build) if it is missing.
IDENTITY="${JUSTDIVE_SIGN_IDENTITY:-JustDive Local Signing}"
if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" --identifier app.justdive.mac "$APP"
else
  echo "note: signing identity '$IDENTITY' not found, using ad-hoc signing"
  codesign --force --sign - --identifier app.justdive.mac "$APP"
fi
echo "Built $APP"
