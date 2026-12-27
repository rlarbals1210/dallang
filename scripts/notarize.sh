#!/bin/bash
# Builds, Developer ID-signs, notarizes, and staples Dallang for distribution.
#
# One-time setup (see README "Notarized builds"):
#   1. A "Developer ID Application" certificate in your keychain.
#   2. xcrun notarytool store-credentials dallang-notary \
#        --apple-id <apple-id> --team-id <TEAMID> --password <app-specific-pw>
#
# Then: ./scripts/notarize.sh
# Env overrides: SIGN_IDENTITY (default: first "Developer ID Application" match),
#                NOTARY_PROFILE (default: dallang-notary)
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')}"
PROFILE="${NOTARY_PROFILE:-dallang-notary}"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)

if ! security find-identity -v -p codesigning | grep -q "Developer ID Application"; then
  echo "error: no 'Developer ID Application' certificate in the keychain." >&2
  echo "Create one at developer.apple.com (Account Holder role required) or via" >&2
  echo "Xcode → Settings → Accounts → Manage Certificates → + → Developer ID Application." >&2
  exit 1
fi

# Signs with the Developer ID and the hardened runtime when there is one.
SIGN_IDENTITY="$IDENTITY" ./scripts/build-app.sh
APP="dist/Dallang.app"
codesign --verify --strict --deep "$APP"

echo "Notarizing the app…"
ditto -c -k --keepParent "$APP" "dist/Dallang-notarize.zip"
xcrun notarytool submit "dist/Dallang-notarize.zip" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
rm "dist/Dallang-notarize.zip"

echo "Building DMG from the stapled app…"
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
DMG="dist/Dallang-$VERSION.dmg"
hdiutil create -volname "Dallang" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"

echo "Notarizing the DMG…"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

echo "Gatekeeper check:"
spctl --assess --type execute -vv "$APP" 2>&1 | sed 's/^/  /'
echo "Built + notarized $DMG — installs on any Mac with zero warnings."
