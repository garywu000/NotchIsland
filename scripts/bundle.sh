#!/bin/bash
# Assemble a SwiftPM executable into a signed .app bundle.
# Usage: scripts/bundle.sh <product> [AppName] [bundle-id]
#   SIGN_IDENTITY  codesign identity (default "-" = ad-hoc; ad-hoc grants of
#                  Accessibility/Screen Recording are lost on every rebuild)
#   CONFIG         debug|release (default release)
#   VERSION, BUILD CFBundleShortVersionString / CFBundleVersion (default 0.0.1 / 1)
#   BUILD_SCRATCH_PATH  Optional local SwiftPM build directory (for synced workspaces).
set -euo pipefail
PRODUCT="${1:?product name}"
APP_NAME="${2:-NotchIsland}"            # the app's display name lives here until we pick one
BUNDLE_ID="${3:-dev.notchisland.app}"
CONFIG="${CONFIG:-release}"
# Default: the self-signed "Notch Island Release" certificate the releases use (so macOS keeps Device Control
# and Input Monitoring across builds and updates, and dev builds share grants with releases); then the first
# valid "Apple Development" identity; otherwise ad-hoc ("-"), which macOS treats as a new app on every build.
RELEASE_CERT_SHA1="6725A4940383BF8A5DA79C75C5D8874814FFF3B1"
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  if security find-identity -p codesigning 2>/dev/null | grep -q "$RELEASE_CERT_SHA1"; then
    SIGN_IDENTITY="$RELEASE_CERT_SHA1"
  else
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')"
    SIGN_IDENTITY="${SIGN_IDENTITY:--}"
  fi
fi
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "$APP_NAME" in ""|.|..|*/*) echo "bundle.sh: invalid app name '$APP_NAME'" >&2; exit 2;; esac
[[ "$BUNDLE_ID" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "bundle.sh: invalid bundle id '$BUNDLE_ID'" >&2; exit 2; }

BUILD_ARGS=(--package-path "$ROOT")
if [[ -n "${BUILD_SCRATCH_PATH:-}" ]]; then BUILD_ARGS+=(--scratch-path "$BUILD_SCRATCH_PATH"); fi
# Siri / Shortcuts: Xcode normally extracts App Intents metadata from compiler-emitted constant values.
# SwiftPM doesn't, so the app is built with the same flags and the metadata tool runs below.
INTENT_ARGS=()
if [[ "$PRODUCT" == "NotchIslandApp" ]]; then
  INTENT_ARGS=(-Xswiftc -emit-const-values
               -Xswiftc -Xfrontend -Xswiftc -const-gather-protocols-file
               -Xswiftc -Xfrontend -Xswiftc "$ROOT/scripts/appintents-protocols.json")
fi
swift build -c "$CONFIG" --product "$PRODUCT" "${BUILD_ARGS[@]}" ${INTENT_ARGS[@]+"${INTENT_ARGS[@]}"}
BIN="$(swift build -c "$CONFIG" --product "$PRODUCT" "${BUILD_ARGS[@]}" ${INTENT_ARGS[@]+"${INTENT_ARGS[@]}"} --show-bin-path)/$PRODUCT"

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
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/"
  codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP/Contents/Resources/libMediaRemoteHelper.dylib"

  # App Intents metadata (Resources/Metadata.appintents): what Siri, Spotlight and Shortcuts read.
  META="$(mktemp -d)"
  find "$ROOT/Sources/NotchIslandApp" -name '*.swift' > "$META/sources.txt"
  # The newest constant-values file for the app module (the build backend names it per module).
  # The const-values files this build actually produced, from the compiler's output-file map for this target,
  # configuration and architecture (leftovers from removed sources are not in it). Codex review r2 #8.
  CONFIG_DIR="$(basename "$(dirname "$BIN")")"
  MAP="$(find "$(dirname "$(dirname "$(dirname "$BIN")")")" \
          -path "*/$CONFIG_DIR/NotchIslandApp-*.build/Objects-normal/$(uname -m)/NotchIslandApp-OutputFileMap.json" | head -1)"
  [[ -n "$MAP" ]] || { echo "bundle.sh: no compiler output-file map for NotchIslandApp" >&2; exit 1; }
  /usr/bin/python3 -I -c 'import json,sys
seen=[]
for entry in json.load(open(sys.argv[1])).values():
    path=entry.get("const-values")
    if path and path not in seen: seen.append(path)
print("\n".join(seen))' "$MAP" > "$META/consts.txt"
  [[ -s "$META/consts.txt" ]] || { echo "bundle.sh: no .swiftconstvalues for NotchIslandApp (App Intents metadata)" >&2; exit 1; }
  SWIFT_BIN="$(xcrun --find swift)"
  xcrun appintentsmetadataprocessor --force --quiet-warnings \
    --output "$APP/Contents/Resources" \
    --toolchain-dir "$(dirname "$(dirname "$(dirname "$SWIFT_BIN")")")" \
    --module-name NotchIslandApp --sdk-root "$(xcrun --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
    --platform-family macOS --deployment-target 26.0 --target-triple "$(uname -m)-apple-macos26.0" \
    --binary-file "$APP/Contents/MacOS/$APP_NAME" \
    --source-file-list "$META/sources.txt" --swift-const-vals-list "$META/consts.txt" >/dev/null
  rm -rf "$META"
  ACTIONS="$APP/Contents/Resources/Metadata.appintents/extract.actionsdata"
  [[ -f "$ACTIONS" ]] || { echo "bundle.sh: App Intents metadata was not produced" >&2; exit 1; }
  # Every Siri action, and the one-sentence start phrase, must be in it.
  for needle in StartIslandTimer PauseIslandTimer ResumeIslandTimer CancelIslandTimer IslandTimerStatus \
                'Start a ${preset} timer in ${applicationName}' 'Use ${applicationName} to set a timer for ${preset}'; do
    grep -qF -- "$needle" "$ACTIONS" || { echo "bundle.sh: App Intents metadata is missing '$needle'" >&2; exit 1; }
  done
fi

# Info.plist built with plutil so names are escaped properly.
P="$APP/Contents/Info.plist"
plutil -create xml1 "$P"
plutil -insert CFBundleExecutable -string "$APP_NAME" "$P"
plutil -insert CFBundleIdentifier -string "$BUNDLE_ID" "$P"
plutil -insert CFBundleName -string "$APP_NAME" "$P"
# Siri, Spotlight and Shortcuts say the app's name; two words are what people say aloud.
if [[ "$PRODUCT" == "NotchIslandApp" ]]; then
  plutil -insert CFBundleDisplayName -string "Notch Island" "$P"
  # Other names Siri should accept for the app ("Notch Island" is the display name).
  plutil -insert INAlternativeAppNames -json '[{"INAlternativeAppName":"NotchIsland"},{"INAlternativeAppName":"the island"},{"INAlternativeAppName":"the notch"}]' "$P"
fi
plutil -insert CFBundlePackageType -string APPL "$P"
plutil -insert CFBundleShortVersionString -string "${VERSION:-0.0.1}" "$P"
plutil -insert CFBundleVersion -string "${BUILD:-1}" "$P"
if [[ "$PRODUCT" == "NotchIslandApp" ]]; then plutil -insert CFBundleIconFile -string AppIcon "$P"; fi
plutil -insert LSMinimumSystemVersion -string 26.0 "$P"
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
