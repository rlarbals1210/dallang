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

echo "Building universal binary…"
swift build -c release --arch arm64 --arch x86_64

BUILD=".build/apple/Products/Release"
APP="dist/Dallang.app"

rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BUILD/Dallang" "$APP/Contents/MacOS/Dallang"
cp Resources/Info.plist "$APP/Contents/"
for bundle in "$BUILD"/*.bundle; do
  [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done
shopt -s nullglob
for dylib in "$BUILD"/*.dylib; do
  cp "$dylib" "$APP/Contents/Frameworks/"
done
shopt -u nullglob
shopt -s nullglob
for fw in "$BUILD"/*.framework; do
  cp -R "$fw" "$APP/Contents/Frameworks/"
done
shopt -u nullglob
/usr/bin/install_name_tool -add_rpath "@executable_path/../Frameworks" \
  "$APP/Contents/MacOS/Dallang" 2>/dev/null || true
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true

echo "Signing (hardened runtime)…"
# Inner code first, then the bundle — never --deep for real signing.
shopt -s nullglob
for dylib in "$APP/Contents/Frameworks/"*.dylib; do
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$dylib"
done
shopt -u nullglob
# Sparkle's nested executables, inside-out (per Sparkle's distribution docs).
SPARKLE_FW="$APP/Contents/Frameworks/Sparkle.framework"
if [ -d "$SPARKLE_FW" ]; then
  for nested in "$SPARKLE_FW"/Versions/B/XPCServices/*.xpc \
                "$SPARKLE_FW"/Versions/B/Autoupdate \
                "$SPARKLE_FW"/Versions/B/Updater.app; do
    [ -e "$nested" ] && codesign --force --options runtime --timestamp --sign "$IDENTITY" "$nested"
  done
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPARKLE_FW"
fi
codesign --force --options runtime --timestamp \
  --entitlements Resources/Dallang.entitlements \
  --sign "$IDENTITY" "$APP"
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
