#!/usr/bin/env bash
# Publish a new version to GitHub Releases; running copies pick it up through the in-app updater.
# Usage: scripts/release.sh 1.2.0 ["release notes"]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLIST="$ROOT_DIR/Resources/Info.plist"
VERSION="${1:-}"
NOTES="${2:-}"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Usage: scripts/release.sh <major.minor.patch> [notes]" >&2
  exit 1
fi

cd "$ROOT_DIR"
if [[ -n "$(git status --porcelain)" ]]; then
  echo "Commit or stash your changes first." >&2
  exit 1
fi
if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then
  echo "Tag v$VERSION already exists." >&2
  exit 1
fi

CURRENT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
if [[ "$CURRENT" != "$VERSION" ]]; then
  /usr/libexec/PlistBuddy \
    -c "Set :CFBundleShortVersionString $VERSION" \
    -c "Set :CFBundleVersion $((BUILD + 1))" \
    "$PLIST"
  git add "$PLIST"
  git commit -m "Release v$VERSION"
fi

swift test
./build.sh

mkdir -p dist
ZIP="dist/ForceQuitHUD.zip"
rm -f "$ZIP"
ditto -c -k --keepParent build/ForceQuitHUD.app "$ZIP"

git tag "v$VERSION"
git push origin HEAD "v$VERSION"

if [[ -n "$NOTES" ]]; then
  gh release create "v$VERSION" "$ZIP" --title "v$VERSION" --notes "$NOTES"
else
  gh release create "v$VERSION" "$ZIP" --title "v$VERSION" --generate-notes
fi
echo "Published v$VERSION"
