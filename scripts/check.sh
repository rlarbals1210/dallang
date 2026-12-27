#!/bin/bash
# 빌드 + 회귀 테스트. 코드를 고친 뒤 이것 하나만 실행하면 된다.
#   ./scripts/check.sh             빌드하고 테스트한다 (설치된 앱은 건드리지 않음)
#   ./scripts/check.sh --install   모두 통과하면 /Applications에 설치하고 실행한다
# 결과는 화면과 .build/check.log 에 남는다. 하나라도 실패하면 0이 아닌 값으로 끝난다.
set -euo pipefail
cd "$(dirname "$0")/.."

INSTALL=0
case "${1:-}" in
  "") ;;
  --install) INSTALL=1 ;;
  *) echo "사용법: ./scripts/check.sh [--install]" >&2; exit 2 ;;
esac

run() {
  echo "=== 1. 빌드 ==="
  ./scripts/build-app.sh
  echo "=== 2. 회귀 테스트 (1분쯤 걸려요) ==="
  python3 Tests/DallangTests/run-regression.py --offline
  if [ "$INSTALL" = 1 ]; then
    echo "=== 3. 설치 ==="
    osascript -e 'quit app "Dallang"' || true
    for _ in $(seq 1 20); do pgrep -x Dallang >/dev/null || break; sleep 0.25; done
    rm -rf /Applications/Dallang.app
    cp -R dist/Dallang.app /Applications/
    open /Applications/Dallang.app
  fi
  echo "=== 모두 통과 ==="
}

mkdir -p .build
run 2>&1 | tee .build/check.log
