#!/bin/zsh
# Publishes dist/<Name>.dmg (from make dmg) as GitHub release v<version>, marked latest.
# Download link that always serves the newest release:
#   https://github.com/<owner>/<repo>/releases/latest/download/<Name>.dmg
set -euo pipefail
cd "${0:A:h}/.."
REPO=${PWD:h}
NAME=$(sed -n 's/.*static let name = "\(.*\)".*/\1/p' Sources/HushCore/Brand.swift)
VERSION=$(sed -n 's/^VERSION = "\(.*\)"/\1/p' "$REPO/hush_backend/__init__.py")
DMG="dist/$NAME.dmg"
TAG="v$VERSION"

[[ -f $DMG ]] || { echo "$DMG missing: run make dmg first" >&2; exit 1; }
xcrun stapler validate -q "$DMG" || { echo "$DMG is not notarized and stapled" >&2; exit 1; }
[[ -z $(git -C "$REPO" status --porcelain) ]] || { echo "uncommitted changes: commit before releasing" >&2; exit 1; }
if gh release view "$TAG" >/dev/null 2>&1; then
  echo "release $TAG exists: bump VERSION in hush_backend/__init__.py" >&2; exit 1
fi

git -C "$REPO" push origin HEAD
gh release create "$TAG" "$DMG" --target "$(git -C "$REPO" rev-parse HEAD)" --latest \
  --title "$NAME $VERSION" --generate-notes
echo "https://github.com/$(gh repo view --json nameWithOwner -q .nameWithOwner)/releases/latest/download/$NAME.dmg"
