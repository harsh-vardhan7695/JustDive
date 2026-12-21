#!/bin/zsh
# Builds JustDive.app into ./build.
# Usage: scripts/build-app.sh [--debug] [--universal]   (--universal: Apple Silicon + Intel)
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=release
UNIVERSAL=0
for a in "$@"; do
  [[ "$a" == "--debug" ]] && CONFIG=debug
  [[ "$a" == "--universal" ]] && UNIVERSAL=1
done
swift build -c $CONFIG --product JustDive
BIN="$(swift build -c $CONFIG --show-bin-path)/JustDive"
APP=build/JustDive.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [[ $UNIVERSAL == 1 ]]; then
  swift build -c $CONFIG --product JustDive --triple x86_64-apple-macosx14.0 --scratch-path .build-x86
  INTEL="$(swift build -c $CONFIG --triple x86_64-apple-macosx14.0 --scratch-path .build-x86 --show-bin-path)/JustDive"
  lipo -create "$BIN" "$INTEL" -output "$APP/Contents/MacOS/JustDive"
else
  cp "$BIN" "$APP/Contents/MacOS/JustDive"
fi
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
