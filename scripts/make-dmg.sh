#!/bin/bash
# Build dist/NotchIsland.dmg: the release app next to an Applications shortcut, ready to drag and drop.
# Usage: scripts/make-dmg.sh <version>      e.g. scripts/make-dmg.sh 0.1.0
#   Signed with the self-signed "Notch Island Release" certificate when it's in the keychain (no name or
#   email in it; keeps permissions across updates), otherwise ad-hoc. Never an Apple Development
#   certificate: that would put its owner's email in every copy.
set -euo pipefail
VERSION="${1:?usage: scripts/make-dmg.sh <version>}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || { echo "make-dmg.sh: version must look like 0.1.0" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export VERSION BUILD="${BUILD:-$(git -C "$ROOT" rev-list --count HEAD)}"
RELEASE_CERT_SHA1="6725A4940383BF8A5DA79C75C5D8874814FFF3B1"
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  if security find-identity -p codesigning 2>/dev/null | grep -q "$RELEASE_CERT_SHA1"; then SIGN_IDENTITY="$RELEASE_CERT_SHA1"
  else echo "make-dmg.sh: release certificate not found; signing ad-hoc" >&2; SIGN_IDENTITY="-"; fi
fi
export SIGN_IDENTITY CONFIG=release
APP="$("$ROOT/scripts/bundle.sh" NotchIslandApp NotchIsland dev.notchisland.app | tail -1)"
codesign --verify --strict "$APP"

STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE:?}"' EXIT
# The bundle keeps its fixed name: the updater looks for NotchIsland.app inside the image.
ditto "$APP" "$STAGE/NotchIsland.app"
OUT="$ROOT/dist/NotchIsland.dmg"
mkdir -p "$ROOT/dist"
rm -f "$OUT"

# dmgbuild (as Sonarc does) writes the window layout, icon spots and backdrop straight into the image's .DS_Store:
# no Finder automation, so it works headless and gives the same window every time. Installed once into a local venv.
VENV="$ROOT/.build/release-tools/venv"
if [[ ! -x "$VENV/bin/dmgbuild" ]]; then
  python3 -m venv "$VENV"
  "$VENV/bin/python" -m pip install --quiet dmgbuild
fi
"$VENV/bin/dmgbuild" -s "$ROOT/scripts/dmg/settings.py" -D app="$STAGE/NotchIsland.app" \
  -D background="$ROOT/scripts/dmg/background.tiff" "Notch Island" "$OUT" >/dev/null

# The app inside must still pass strict verification (a stray FinderInfo attribute would break it).
MNT="$(mktemp -d)"
hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$MNT" "$OUT"
status=0
codesign --verify --deep --strict "$MNT/NotchIsland.app" || status=$?
hdiutil detach -quiet "$MNT" || hdiutil detach -quiet -force "$MNT" || true
rmdir "$MNT" 2>/dev/null || true
[[ $status -eq 0 ]] || { echo "make-dmg.sh: the app inside the image fails strict signature verification" >&2; exit 1; }
hdiutil verify -quiet "$OUT"
echo "$OUT ($(du -h "$OUT" | cut -f1), version $VERSION build $BUILD)"
shasum -a 256 "$OUT"
