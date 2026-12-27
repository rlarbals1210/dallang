#!/bin/bash
# 다른 사람에게 나눠 줄 파일을 만든다: dist/release 안에
#   Dallang-<버전>.dmg   내려받을 앱
#   appcast.xml          이미 받은 사람의 앱이 새 버전을 알아보는 목록
# 빌드와 테스트를 통과해야 만들고, GitHub에 올리지는 않는다.
#
# 먼저 할 일: Resources/Info.plist 의 버전과 빌드 번호를 올리고,
# docs/releases/<버전>.md 에 바뀐 점을 적는다(업데이트 창에 그대로 보인다).
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="https://github.com/rlarbals1210/dallang"
TOOLS=".build/artifacts/sparkle/Sparkle/bin"
plist() { local value; value=$(/usr/libexec/PlistBuddy -c "Print :$1" Resources/Info.plist 2>/dev/null) && echo "$value" || true; }
stop() { echo "$*" >&2; exit 1; }

VERSION=$(plist CFBundleShortVersionString)
BUILD=$(plist CFBundleVersion)
KEY=$(plist SUPublicEDKey)
NOTES="docs/releases/$VERSION.md"

echo "=== 준비 확인: $VERSION ($BUILD) ==="
[ -s "$NOTES" ] || stop "$NOTES 가 없어요. 이번 버전에서 바뀐 점을 적어 주세요."
[ -n "$KEY" ] || stop "Info.plist에 SUPublicEDKey가 없어요. 업데이트 서명 열쇠부터 만들어 주세요(AGENTS.md 참고)."
# 빌드 번호가 그대로면 이미 받은 사람에게 새 버전으로 보이지 않는다.
LATEST=$(curl -fsSL -m 20 "$REPO/releases/latest/download/appcast.xml" 2>/dev/null \
  | grep -oE "<sparkle:version>[0-9]+" | grep -oE "[0-9]+$" | sort -n | tail -1 || true)
if [ -n "$LATEST" ] && [ "$BUILD" -le "$LATEST" ]; then
  stop "빌드 번호 $BUILD 는 이미 올린 $LATEST 보다 커야 해요."
fi

./scripts/check.sh
APP="dist/Dallang.app"

echo "=== 3. 나눠 줘도 되는지 확인 ==="
[ "$("$TOOLS/generate_keys" --account dallang -p)" = "$KEY" ] \
  || stop "키체인의 업데이트 서명 열쇠가 앱에 적힌 것과 달라요."
# 임시 서명이면 업데이트할 때마다 받은 사람의 권한이 모두 풀린다.
if codesign -dv "$APP" 2>&1 | grep -q "Signature=adhoc"; then
  stop "서명 인증서가 없어요. 'Dallang Dev' 인증서를 만든 뒤 다시 실행해 주세요(README 참고)."
fi
# 만든 사람의 폴더 이름이 앱에 남으면 안 된다.
if LEAKS=$(grep -rlaE "/Users/[A-Za-z0-9._-]+" "$APP"); then
  stop "앱 안에 개인 폴더 경로가 남아 있어요: $LEAKS"
fi
for license in Dallang MediaRemoteAdapter Sparkle; do
  [ -s "$APP/Contents/Resources/Licenses/$license.txt" ] || stop "$license 라이선스가 앱에 없어요."
done

echo "=== 4. DMG 만들기 ==="
OUT="dist/release"
DMG="$OUT/Dallang-$VERSION.dmg"
mkdir -p "$OUT"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Dallang.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Dallang" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

echo "=== 5. 업데이트 목록 만들기 (키체인 창이 뜨면 허용) ==="
cp "$NOTES" "$OUT/Dallang-$VERSION.md"
"$TOOLS/generate_appcast" --account dallang --embed-release-notes --maximum-deltas 0 \
  --download-url-prefix "$REPO/releases/download/v$VERSION/" --link "$REPO" "$OUT"
rm "$OUT/Dallang-$VERSION.md"
grep -q "<sparkle:version>$BUILD<" "$OUT/appcast.xml" || stop "업데이트 목록에 이번 버전이 없어요."
grep -q "sparkle:edSignature=" "$OUT/appcast.xml" || stop "DMG에 서명하지 못했어요."
"$TOOLS/sign_update" --account dallang --verify "$OUT/appcast.xml" || stop "업데이트 목록의 서명이 맞지 않아요."

echo "=== 만들었어요 ==="
ls -lh "$OUT"
shasum -a 256 "$DMG"
echo "GitHub Releases에 태그 v$VERSION 으로 두 파일을 함께 올리면 배포돼요."
