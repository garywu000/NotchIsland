#!/bin/bash
# Assemble a SwiftPM executable into a signed .app bundle.
# Usage: scripts/bundle.sh <product> [AppName] [bundle-id]
#   SIGN_IDENTITY  codesign identity (default "-" = ad-hoc; ad-hoc grants of
#                  Accessibility/Screen Recording are lost on every rebuild)
#   CONFIG         debug|release (default release)
#   BUILD_SCRATCH_PATH  Optional local SwiftPM build directory (for synced workspaces).
set -euo pipefail
PRODUCT="${1:?product name}"
APP_NAME="${2:-NotchIsland}"            # the app's display name lives here until we pick one
BUNDLE_ID="${3:-dev.notchisland.app}"
CONFIG="${CONFIG:-release}"
# Default: the first VALID "Apple Development" identity (stable, so macOS keeps Accessibility grants across
# rebuilds); otherwise ad-hoc ("-"), which macOS treats as a new app on every build.
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')"
  SIGN_IDENTITY="${SIGN_IDENTITY:--}"
fi
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "$APP_NAME" in ""|.|..|*/*) echo "bundle.sh: invalid app name '$APP_NAME'" >&2; exit 2;; esac
[[ "$BUNDLE_ID" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "bundle.sh: invalid bundle id '$BUNDLE_ID'" >&2; exit 2; }

BUILD_ARGS=(--package-path "$ROOT")
if [[ -n "${BUILD_SCRATCH_PATH:-}" ]]; then BUILD_ARGS+=(--scratch-path "$BUILD_SCRATCH_PATH"); fi
swift build -c "$CONFIG" --product "$PRODUCT" "${BUILD_ARGS[@]}"
BIN="$(swift build -c "$CONFIG" --product "$PRODUCT" "${BUILD_ARGS[@]}" --show-bin-path)/$PRODUCT"

mkdir -p "$ROOT/dist"
DIST="$(cd "$ROOT/dist" && pwd -P)"
[[ "$DIST" == "$(cd "$ROOT" && pwd -P)/dist" ]] || { echo "bundle.sh: dist/ must be a real folder inside the repo" >&2; exit 2; }
FINAL="$DIST/$APP_NAME.app"
APP="$(mktemp -d "$DIST/.staging.XXXXXX")/$APP_NAME.app"   # build in staging, swap in at the end
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
# The app's Now Playing helper (loaded into /usr/bin/perl at runtime).
if [[ "$PRODUCT" == "NotchIslandApp" ]]; then
  swift build -c "$CONFIG" --product MediaRemoteHelper "${BUILD_ARGS[@]}"
  cp "$(dirname "$BIN")/libMediaRemoteHelper.dylib" "$APP/Contents/Resources/"
  cp "$ROOT/Resources/notchisland" "$APP/Contents/Resources/"
  codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP/Contents/Resources/libMediaRemoteHelper.dylib"
fi

# Info.plist built with plutil so names are escaped properly.
P="$APP/Contents/Info.plist"
plutil -create xml1 "$P"
plutil -insert CFBundleExecutable -string "$APP_NAME" "$P"
plutil -insert CFBundleIdentifier -string "$BUNDLE_ID" "$P"
plutil -insert CFBundleName -string "$APP_NAME" "$P"
plutil -insert CFBundlePackageType -string APPL "$P"
plutil -insert CFBundleShortVersionString -string 0.0.1 "$P"
plutil -insert CFBundleVersion -string 1 "$P"
plutil -insert LSMinimumSystemVersion -string 27.0 "$P"
plutil -insert LSUIElement -bool true "$P"
plutil -insert NSHighResolutionCapable -bool true "$P"
plutil -insert NSAppleEventsUsageDescription -string "Reads what Spotify, Music and QuickTime are playing and changes Dark Mode when you tap the control." "$P"
plutil -insert NSBluetoothAlwaysUsageDescription -string "Shows a pop-up when your AirPods or headphones connect." "$P"
plutil -insert NSCalendarsFullAccessUsageDescription -string "Shows your next event in the notch." "$P"
plutil -insert NSFocusStatusUsageDescription -string "NotchIsland shows whether a Focus is on so the Focus button is accurate." "$P"
plutil -insert NSAudioCaptureUsageDescription -string "NotchIsland adjusts individual app audio locally when you choose a lower volume or mute. Audio is never stored." "$P"
plutil -insert NSCameraUsageDescription -string "NotchIsland shows a mirror of your camera when you ask for it. Video never leaves your Mac and is never recorded." "$P"
plutil -insert CFBundleURLTypes -json '[{"CFBundleURLName":"dev.notchisland.activity","CFBundleURLSchemes":["notchisland"]}]' "$P"
plutil -lint "$P" >/dev/null
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP"
# Rollback-safe swap: keep the old bundle until the new one is in place.
if [[ -e "$FINAL" ]]; then mv "$FINAL" "$FINAL.old"; fi
if mv "$APP" "$FINAL"; then rm -rf "$FINAL.old"; else [[ -e "$FINAL.old" ]] && mv "$FINAL.old" "$FINAL"; exit 1; fi
rmdir "$(dirname "$APP")"
echo "$FINAL"
