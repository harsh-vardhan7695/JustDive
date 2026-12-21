#!/bin/sh
# JustDive installer — https://justdive.space
# Downloads the latest release from GitHub, verifies its SHA-256 checksum,
# and installs JustDive.app into /Applications (or ~/Applications). No sudo.
# Read before running: curl -fsSL https://justdive.space/install.sh | less
set -eu

REPO="harsh-vardhan7695/JustDive"
BASE="https://github.com/$REPO/releases/latest/download"
DMG="JustDive-macOS.dmg"

say() { printf '\033[1;36m›\033[0m %s\n' "$1"; }
die() { printf '\033[1;31m✗\033[0m %s\n' "$1" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || die "JustDive runs on macOS only."
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 14 ] || die "JustDive needs macOS 14 (Sonoma) or later."

tmp=$(mktemp -d)
cleanup() { hdiutil detach "$tmp/mnt" -quiet >/dev/null 2>&1 || true; rm -rf "$tmp"; }
trap cleanup EXIT INT TERM

say "Downloading JustDive…"
curl -fsSL --proto '=https' --tlsv1.2 -o "$tmp/$DMG" "$BASE/$DMG" || die "Download failed."
curl -fsSL --proto '=https' --tlsv1.2 -o "$tmp/$DMG.sha256" "$BASE/$DMG.sha256" || die "Checksum download failed."

expected=$(awk '{print $1}' "$tmp/$DMG.sha256")
actual=$(shasum -a 256 "$tmp/$DMG" | awk '{print $1}')
[ -n "$expected" ] && [ "$expected" = "$actual" ] || die "Checksum mismatch. Nothing was installed."
say "Checksum verified."

dest="/Applications"
if [ ! -w "$dest" ]; then dest="$HOME/Applications"; mkdir -p "$dest"; fi

mkdir "$tmp/mnt"
hdiutil attach "$tmp/$DMG" -nobrowse -readonly -mountpoint "$tmp/mnt" -quiet || die "Could not open the disk image."
if pgrep -x JustDive >/dev/null 2>&1; then
  say "Quitting the running JustDive…"
  osascript -e 'tell application id "app.justdive.mac" to quit' >/dev/null 2>&1 || true
  sleep 1
fi
rm -rf "$dest/JustDive.app"
ditto "$tmp/mnt/JustDive.app" "$dest/JustDive.app"

say "Installed to $dest/JustDive.app"
open "$dest/JustDive.app"
say "Grant the permissions it asks for, then add your API key in Settings → Brain."
