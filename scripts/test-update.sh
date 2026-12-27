#!/bin/bash
# 자동 업데이트가 실제로 되는지 이 Mac에서만 시험한다. GitHub에는 아무것도 올리지 않는다.
# 지금 만든 앱을 /Applications/Dallang-test.app 으로 띄우고, 이 Mac 안의 서버가 주는
# 가짜 새 버전(9.9.9)으로 바뀌는지 본다. 끝나면 시험용 앱을 지우고 원래 앱을 다시 연다.
# 먼저 ./scripts/check.sh 로 앱을 만들어 둔다.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="dist/Dallang.app"
TEST="/Applications/Dallang-test.app"
TOOLS=".build/artifacts/sparkle/Sparkle/bin"
ID="io.github.rlarbals1210.dallang"
PORT=47811
NEW="9.9.9"
stop() { echo "$*" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "$1" "$2/Contents/Info.plist"; }

[ -d "$APP" ] || stop "먼저 ./scripts/check.sh 를 실행해 주세요."
KEY=$(plist "Print :SUPublicEDKey" "$APP") || stop "앱에 업데이트 서명 열쇠가 없어요."
[ "$("$TOOLS/generate_keys" --account dallang -p)" = "$KEY" ] || stop "키체인의 열쇠가 앱에 적힌 것과 달라요."
IDENTITY=$(security find-identity -p codesigning 2>/dev/null \
  | awk -F'"' '/"(Dallang|Atoll) Dev"/ {split($0, a, " "); print a[2]; exit}')
[ -n "$IDENTITY" ] || stop "'Dallang Dev' 인증서가 없어요(README 참고)."

quit_dallang() {
  osascript -e "quit app id \"$ID\"" >/dev/null 2>&1 || true
  for _ in $(seq 1 40); do pgrep -x Dallang >/dev/null || return 0; sleep 0.25; done
  stop "Dallang이 종료되지 않아요. 직접 종료한 뒤 다시 실행해 주세요."
}

WORK=$(mktemp -d)
SERVER=""
cleanup() {
  if [ -n "$SERVER" ]; then
    kill "$SERVER" 2>/dev/null || true
    wait "$SERVER" 2>/dev/null || true # no "Terminated" line at the end
  fi
  (quit_dallang) || true
  rm -rf "$TEST" "$WORK"
  [ ! -d /Applications/Dallang.app ] || open /Applications/Dallang.app
}
trap cleanup EXIT

# 시험용 앱은 이 Mac 안의 서버를 보게 하고 다시 서명한다.
test_copy() {
  ditto "$APP" "$1"
  plist "Set :SUFeedURL http://127.0.0.1:$PORT/appcast.xml" "$1"
  plist "Add :NSAppTransportSecurity dict" "$1"
  plist "Add :NSAppTransportSecurity:NSAllowsArbitraryLoads bool true" "$1"
}
sign() { codesign --force --entitlements Resources/Dallang.entitlements --sign "$IDENTITY" "$1" 2>/dev/null; }

echo "=== 1. 가짜 새 버전 $NEW 만들기 (키체인 창이 뜨면 허용) ==="
mkdir -p "$WORK/dmg" "$WORK/feed"
test_copy "$WORK/dmg/Dallang.app"
plist "Set :CFBundleShortVersionString $NEW" "$WORK/dmg/Dallang.app"
plist "Set :CFBundleVersion 99999" "$WORK/dmg/Dallang.app"
sign "$WORK/dmg/Dallang.app"
hdiutil create -volname "Dallang" -srcfolder "$WORK/dmg" -format UDZO "$WORK/feed/Dallang-$NEW.dmg" >/dev/null
printf '## 시험용 업데이트\n\n- 이 창이 보이면 업데이트 확인이 잘 되는 거예요.\n- **설치 & 재실행**을 눌러 주세요.\n' > "$WORK/feed/Dallang-$NEW.md"
"$TOOLS/generate_appcast" --account dallang --embed-release-notes --maximum-deltas 0 \
  --download-url-prefix "http://127.0.0.1:$PORT/" "$WORK/feed"
"$TOOLS/sign_update" --account dallang --verify "$WORK/feed/appcast.xml" || stop "업데이트 목록의 서명이 맞지 않아요."

echo "=== 2. 지금 버전을 시험용으로 띄우기 ==="
quit_dallang
rm -rf "$TEST"
test_copy "$TEST"
sign "$TEST"
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$WORK/feed" >"$WORK/server.log" 2>&1 &
SERVER=$!
# 오늘 이미 확인했어도 켜자마자 확인하게 한다.
defaults delete "$ID" SULastCheckTime >/dev/null 2>&1 || true
open "$TEST"

echo
echo "노치에 '새 버전 $NEW'가 뜨는지 보고, 톱니바퀴 → 업데이트를 눌러 설치해 주세요."
echo "10분 동안 기다려요. 그만두려면 Ctrl+C."
for _ in $(seq 1 600); do
  if [ "$(plist "Print :CFBundleShortVersionString" "$TEST" 2>/dev/null)" = "$NEW" ] && pgrep -x Dallang >/dev/null; then
    codesign --verify --strict --deep "$TEST" || stop "바뀐 앱의 서명이 깨졌어요."
    echo "=== 성공: $(plist "Print :CFBundleShortVersionString" "$APP") → $NEW 로 바뀌고 다시 켜졌어요 ==="
    read -r -p "노치가 잘 보이는지 확인하고 Enter를 누르면 원래 앱으로 돌아가요. " _
    exit 0
  fi
  sleep 1
done
echo "--- 서버 기록 ---" >&2
cat "$WORK/server.log" >&2
stop "10분 안에 업데이트되지 않았어요."
