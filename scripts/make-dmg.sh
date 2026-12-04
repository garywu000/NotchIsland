#!/bin/bash
# Build dist/NotchIsland.dmg: the release app next to an Applications shortcut, ready to drag and drop.
# Usage: scripts/make-dmg.sh <version>      e.g. scripts/make-dmg.sh 0.1.0
#   Signed ad-hoc unless SIGN_IDENTITY is set. Release builds should use a Developer ID identity
#   (and be notarized); an Apple Development certificate would put its owner's email in every copy.
set -euo pipefail
VERSION="${1:?usage: scripts/make-dmg.sh <version>}"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || { echo "make-dmg.sh: version must look like 0.1.0" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export VERSION BUILD="${BUILD:-$(git -C "$ROOT" rev-list --count HEAD)}"
export SIGN_IDENTITY="${SIGN_IDENTITY:--}" CONFIG=release
APP="$("$ROOT/scripts/bundle.sh" NotchIslandApp NotchIsland dev.notchisland.app | tail -1)"
codesign --verify --strict "$APP"

STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/NotchIsland.app"
ln -s /Applications "$STAGE/Applications"
OUT="$ROOT/dist/NotchIsland.dmg"
rm -f "$OUT"
hdiutil create -quiet -volname "Notch Island" -srcfolder "$STAGE" -fs HFS+ -format ULFO -ov "$OUT"
hdiutil verify -quiet "$OUT"
echo "$OUT ($(du -h "$OUT" | cut -f1), version $VERSION build $BUILD)"
shasum -a 256 "$OUT"
