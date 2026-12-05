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

STAGE="$(mktemp -d)"; MNT="$(mktemp -d)"; RW="$(mktemp -u).rw.dmg"
cleanup() {
  # Never delete through a volume that is still attached.
  if mount | grep -q " on $MNT "; then hdiutil detach -quiet "$MNT" || hdiutil detach -quiet -force "$MNT" || true; fi
  if mount | grep -q " on $MNT "; then
    echo "make-dmg.sh: $MNT is still attached (image $RW); detach it with: hdiutil detach -force \"$MNT\"" >&2
    rm -rf "$STAGE"
  else
    rm -rf "$MNT" "$STAGE" "$RW"
  fi
}
trap cleanup EXIT
ditto "$APP" "$STAGE/NotchIsland.app"
ln -s /Applications "$STAGE/Applications"
OUT="$ROOT/dist/NotchIsland.dmg"
rm -f "$OUT"

if [[ "${NO_FINDER_LAYOUT:-0}" == 1 ]]; then
  # Headless (no Finder): a plain window, built straight into the compressed image.
  hdiutil create -quiet -volname "Notch Island" -srcfolder "$STAGE" -fs HFS+ -format ULFO -ov "$OUT"
else
  # The window backdrop, drawn at 1x and 2x and joined so Retina screens get the sharp one.
  mkdir "$STAGE/.background"
  swift "$ROOT/scripts/dmg-background.swift" "$STAGE/bg1.png" 1
  swift "$ROOT/scripts/dmg-background.swift" "$STAGE/bg2.png" 2
  tiffutil -cathidpicheck "$STAGE/bg1.png" "$STAGE/bg2.png" -out "$STAGE/.background/background.tiff" >/dev/null
  rm "$STAGE/bg1.png" "$STAGE/bg2.png"
  hdiutil create -quiet -volname "Notch Island" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW"
  hdiutil attach -quiet -noautoopen -mountpoint "$MNT" "$RW"
  # Finder lays out the window (size, icon spots, backdrop) and saves it in the volume's .DS_Store.
  # Positions match scripts/dmg-background.swift.
  osascript <<OSA
tell application "Finder"
  set d to (POSIX file "$MNT" as alias)
  open d
  set w to container window of d
  set current view of w to icon view
  set toolbar visible of w to false
  set statusbar visible of w to false
  set bounds of w to {200, 120, 840, 548}
  set o to icon view options of w
  set arrangement of o to not arranged
  set icon size of o to 112
  set text size of o to 13
  set background picture of o to file ".background:background.tiff" of d
  set position of item "NotchIsland.app" of d to {170, 205}
  set position of item "Applications" of d to {470, 205}
  update d without registering applications
  delay 1
  close w
end tell
OSA
  sync
  rm -rf "$MNT/.fseventsd"
  hdiutil detach -quiet "$MNT" || { sleep 2; hdiutil detach -quiet -force "$MNT"; }
  hdiutil convert -quiet "$RW" -format ULFO -o "$OUT"
fi
hdiutil verify -quiet "$OUT"
echo "$OUT ($(du -h "$OUT" | cut -f1), version $VERSION build $BUILD)"
shasum -a 256 "$OUT"
