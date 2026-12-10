#!/bin/bash
# Publish a GitHub release with the disk image: scripts/release.sh 0.1.0
# The asset is always named NotchIsland.dmg, so this link always serves the newest one:
#   https://github.com/garywu000/NotchIsland/releases/latest/download/NotchIsland.dmg
set -euo pipefail
VERSION="${1:?usage: scripts/release.sh <version>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
[[ -z "$(git status --porcelain)" ]] || { echo "release.sh: commit or stash your changes first" >&2; exit 1; }
[[ "$(git rev-parse --abbrev-ref HEAD)" == main ]] || { echo "release.sh: release from main" >&2; exit 1; }
git fetch -q origin main
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "release.sh: main must match origin/main" >&2; exit 1; }
# The app installs an update only if NotchIsland.dmg matches this signature (scripts/update-signing.swift).
PUB="$(swift scripts/update-signing.swift public)" || { echo "release.sh: no update-signing key; see scripts/update-signing.swift" >&2; exit 1; }
# Releases always go to the public repo the app's updater reads, wherever this script runs from.
REPO="$(sed -n 's/.*static let repository = "\(.*\)".*/\1/p' Sources/IslandCore/AppUpdate.swift)"
[[ -n "$REPO" ]] || { echo "release.sh: couldn't read the update repository from AppUpdate.swift" >&2; exit 1; }
PIN="$(sed -n 's/.*updatePublicKey = "\(.*\)".*/\1/p' Sources/IslandCore/AppUpdate.swift)"
[[ -n "$PIN" && "$PUB" == "$PIN" ]] || { echo "release.sh: the signing key doesn't match the key built into the app" >&2; exit 1; }
security find-identity -p codesigning 2>/dev/null | grep -q "6725A4940383BF8A5DA79C75C5D8874814FFF3B1" \
  || { echo "release.sh: the Notch Island Release certificate isn't in the keychain (backup: ~/.config/notchisland/release-cert.p12)" >&2; exit 1; }
make test
SIGN_IDENTITY="6725A4940383BF8A5DA79C75C5D8874814FFF3B1" scripts/make-dmg.sh "$VERSION"
swift scripts/update-signing.swift sign dist/NotchIsland.dmg > dist/NotchIsland.dmg.sig
swift scripts/update-signing.swift verify dist/NotchIsland.dmg "$(cat dist/NotchIsland.dmg.sig)" "$PIN"
# Tag the public main, which the sync PR has already made identical to this tree.
gh release create "v$VERSION" dist/NotchIsland.dmg dist/NotchIsland.dmg.sig --repo "$REPO" --target main \
  --title "Notch Island $VERSION" --notes-file "${NOTES:-/dev/stdin}"
