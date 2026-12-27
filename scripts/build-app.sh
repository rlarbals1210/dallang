#!/bin/bash
# Builds Dallang.app into dist/ from the SPM executable target.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
swift build -c "$CONFIG"

BUILD=".build/$CONFIG"
APP="dist/Dallang.app"

rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BUILD/Dallang" "$APP/Contents/MacOS/Dallang"
cp Resources/Info.plist "$APP/Contents/"

# Named one by one: .build can still hold parts of older versions.
cp "$BUILD/libMediaRemoteAdapter.dylib" "$APP/Contents/Frameworks/"
cp Sources/MediaRemoteAdapter/mediaremote-adapter.pl "$APP/Contents/Resources/"
# Debug notes hold the full folder names of whoever built the app.
strip -S "$APP/Contents/MacOS/Dallang" "$APP/Contents/Frameworks/libMediaRemoteAdapter.dylib"

# Updates. Its XPC services are only for sandboxed apps.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
ditto ".build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$SPARKLE"
rm -rf "$SPARKLE/XPCServices" "$SPARKLE/Versions/B/XPCServices"

# The licences have to travel with the app.
mkdir -p "$APP/Contents/Resources/Licenses"
cp LICENSE "$APP/Contents/Resources/Licenses/Dallang.txt"
cp Sources/MediaRemoteAdapter/LICENSE "$APP/Contents/Resources/Licenses/MediaRemoteAdapter.txt"
cp .build/checkouts/Sparkle/LICENSE "$APP/Contents/Resources/Licenses/Sparkle.txt"

/usr/bin/install_name_tool -add_rpath "@executable_path/../Frameworks" \
  "$APP/Contents/MacOS/Dallang" 2>/dev/null || true

if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
fi

# Inner code first, then the app. Never --deep: it would hand Dallang's own
# permissions to the update helpers as well.
sign_app() { # identity, extra codesign options…
  local identity="$1" inner
  shift
  for inner in "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE" \
               "$APP/Contents/Frameworks/libMediaRemoteAdapter.dylib"; do
    codesign --force "$@" --sign "$identity" "$inner"
  done
  codesign --force "$@" --entitlements Resources/Dallang.entitlements --sign "$identity" "$APP"
}

# Sign with Developer ID when available so TCC grants (accessibility, screen
# recording) survive rebuilds; ad-hoc otherwise. Pin by hash, not name — the
# keychain also holds Apple Development certs that would match a substring.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning \
  | awk '/Developer ID Application/ {print $2; exit}')}"
if [ -n "$IDENTITY" ]; then
  sign_app "$IDENTITY" --options runtime --timestamp
else
  # No Developer ID: use the self-signed "Dallang Dev" code-signing certificate
  # when present (Keychain Access → Certificate Assistant → Create a
  # Certificate…, type "Code Signing"). A stable identity keeps macOS
  # privacy grants (Accessibility, Screen Recording, Automation) across
  # rebuilds; ad-hoc signatures change every build and lose them.
  # "Atoll Dev" is the same certificate from before the app was renamed.
  LOCAL_IDENTITY="$(security find-identity -p codesigning 2>/dev/null \
    | awk -F'"' '/"(Dallang|Atoll) Dev"/ {split($0, a, " "); print a[2]; exit}')"
  if [ -n "$LOCAL_IDENTITY" ]; then
    echo "Signing with local identity ($LOCAL_IDENTITY)"
    sign_app "$LOCAL_IDENTITY"
  else
    echo "Note: no \"Dallang Dev\" certificate found — ad-hoc signing (permissions reset after each build)."
    sign_app -
  fi
fi
codesign --verify --strict --deep "$APP"
echo "Built $APP"
