#!/bin/bash
# 다른 사람에게 나눠 줄 파일을 만든다: dist/Dallang-<버전>.dmg
# 빌드와 테스트를 통과해야 만들고, GitHub에 올리지는 않는다.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/check.sh
APP="dist/Dallang.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")

echo "=== 3. 나눠 줘도 되는지 확인 ==="
# 임시 서명이면 업데이트할 때마다 받은 사람의 권한이 모두 풀린다.
if codesign -dv "$APP" 2>&1 | grep -q "Signature=adhoc"; then
  echo "서명 인증서가 없어요. 'Dallang Dev' 인증서를 만든 뒤 다시 실행해 주세요(README 참고)." >&2
  exit 1
fi
# 만든 사람의 폴더 이름이 앱에 남으면 안 된다.
if LEAKS=$(grep -rlaE "/Users/[A-Za-z0-9._-]+" "$APP"); then
  echo "앱 안에 개인 폴더 경로가 남아 있어요:" >&2
  echo "$LEAKS" >&2
  exit 1
fi
[ -s "$APP/Contents/Resources/Licenses/MediaRemoteAdapter.txt" ]

echo "=== 4. DMG 만들기 ==="
DMG="dist/Dallang-$VERSION.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Dallang" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
echo "만들었어요: $DMG"
shasum -a 256 "$DMG"
