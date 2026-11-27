#!/bin/bash
# Assemble a SwiftPM executable into a signed .app bundle.
# Usage: scripts/bundle.sh <product> [AppName] [bundle-id]
#   SIGN_IDENTITY  codesign identity (default "-" = ad-hoc; ad-hoc grants of
#                  Accessibility/Screen Recording are lost on every rebuild)
#   CONFIG         debug|release (default release)
set -euo pipefail
PRODUCT="${1:?product name}"
APP_NAME="${2:-NotchIsland}"            # the app's display name lives here until we pick one
BUNDLE_ID="${3:-dev.notchisland.app}"
CONFIG="${CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "$APP_NAME" in ""|.|..|*/*) echo "bundle.sh: invalid app name '$APP_NAME'" >&2; exit 2;; esac

swift build -c "$CONFIG" --product "$PRODUCT" --package-path "$ROOT"
BIN="$(swift build -c "$CONFIG" --product "$PRODUCT" --package-path "$ROOT" --show-bin-path)/$PRODUCT"

mkdir -p "$ROOT/dist"
FINAL="$ROOT/dist/$APP_NAME.app"
APP="$(mktemp -d "$ROOT/dist/.staging.XXXXXX")/$APP_NAME.app"   # build in staging, swap in at the end
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>27.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Reads what Spotify, Music and QuickTime are playing so it can show it in the notch.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Shows your next event in the notch.</string>
</dict></plist>
PLIST
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP"
rm -rf "$FINAL"; mv "$APP" "$FINAL"; rmdir "$(dirname "$APP")"
echo "$FINAL"
