#!/bin/zsh
# Packages a universal JustDive.app into build/JustDive-macOS.dmg plus a SHA-256 file.
# Upload both to a GitHub release, e.g.:
#   gh release create v1.0.0 build/JustDive-macOS.dmg build/JustDive-macOS.dmg.sha256
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build-app.sh --universal
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
ditto build/JustDive.app "$STAGE/JustDive.app"
ln -s /Applications "$STAGE/Applications"
DMG=build/JustDive-macOS.dmg
rm -f "$DMG"
hdiutil create -volname "JustDive" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null
(cd build && shasum -a 256 JustDive-macOS.dmg > JustDive-macOS.dmg.sha256)
echo "Built $DMG ($(du -h "$DMG" | cut -f1)) · $(cat build/JustDive-macOS.dmg.sha256)"
