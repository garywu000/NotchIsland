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
make test
scripts/make-dmg.sh "$VERSION"
gh release create "v$VERSION" dist/NotchIsland.dmg --target "$(git rev-parse HEAD)" \
  --title "Notch Island $VERSION" --notes-file "${NOTES:-/dev/stdin}"
