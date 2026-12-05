#!/bin/zsh
# Builds dist/<Name>-<version>.dmg for distribution: the app signed with a Developer ID and secure
# timestamps, notarized and stapled, inside a signed, notarized and stapled disk image.
#
#   DEVELOPER_ID     Developer ID Application identity, name or SHA-1 (default: the maintainer's)
#   NOTARY_PROFILE   notarytool keychain profile (default: notarytool), created once with
#                    xcrun notarytool store-credentials <profile> --apple-id <email> --team-id <TEAMID>
set -euo pipefail
cd "${0:A:h}/.."
REPO=${PWD:h}
NAME=$(sed -n 's/.*static let name = "\(.*\)".*/\1/p' Sources/HushCore/Brand.swift)
VERSION=$(sed -n 's/^VERSION = "\(.*\)"/\1/p' "$REPO/hush_backend/__init__.py")
DEVELOPER_ID=${DEVELOPER_ID:-257F9FE7014D13B9418208E32FBF094065404B6D}
NOTARY_PROFILE=${NOTARY_PROFILE:-notarytool}
APP="dist/$NAME.app"
DMG="dist/$NAME-$VERSION.dmg"

# Apple only notarizes Developer ID signatures: stop before a long build if the identity is missing.
security find-identity -v -p codesigning | grep -F "$DEVELOPER_ID" | grep -q "Developer ID Application" \
  || { echo "no Developer ID Application identity matching $DEVELOPER_ID in the keychain" >&2; exit 1; }

# Exits unless Apple accepts the submission; prints the log id to inspect when it is refused.
notarize() {
  local out
  out=$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1) || true
  echo "$out"
  grep -q "status: Accepted" <<< "$out" \
    || { echo "notarization refused, see: xcrun notarytool log <id> --keychain-profile $NOTARY_PROFILE" >&2; exit 1; }
}

DIST=1 DEVELOPER_ID=$DEVELOPER_ID scripts/bundle.sh

# The app is stapled on its own too, so a copy taken out of the image opens offline.
ditto -c -k --keepParent "$APP" dist/notarize.zip
notarize dist/notarize.zip
rm -f dist/notarize.zip
xcrun stapler staple "$APP"

# Drag-to-install layout: the app next to a link to /Applications.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"

codesign --force --timestamp --sign "$DEVELOPER_ID" "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"

spctl -a -vv "$APP"
spctl -a -t open --context context:primary-signature -v "$DMG"
xcrun stapler validate "$DMG"
echo "$DMG ($(du -h "$DMG" | cut -f1), notarized)"
