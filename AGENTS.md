# Dallang(달랑) — 에이전트 안내서

MacBook 노치를 쓰는 macOS 앱이다. 닫힌 노치에는 짧은 알림을, 열린 노치에는 미디어·빠른 조절·
AI 사용량·설정을 보여준다. SwiftUI + AppKit, Swift Package Manager, 샌드박스 없음.

- 대상: Apple Silicon Mac, macOS 14 이상
- 어디를 고칠지: **[docs/MAP.md](docs/MAP.md)** 를 먼저 본다.
- 원본 프로젝트(rutmehta/Atoll)에 있던 보관함, 거울, 메모, 할 일, 타이머, 단축어, 노치에서 승인은
  일부러 뺀 기능이다. 되살리지 않는다.

## 일하는 순서

1. `git status` 로 다른 사람의 미커밋 변경이 있는지 본다. 있으면 되돌리거나 정리하지 않는다.
2. `docs/MAP.md` 에서 파일을 찾고, 고치기 전에 그 파일을 끝까지 읽는다.
3. 요청받은 것만 최소한으로 고친다. 관련 없는 정리는 제안만 한다.
4. `./scripts/check.sh` 를 통과시킨다. Xcode 26 이상(또는 같은 버전의 Command Line Tools)이 필요하다.
   macOS가 아니라서 실행할 수 없다면, 실행하지 않았다고 분명히 말한다.
   GitHub에 올리면 같은 검사가 자동으로 돈다 (`.github/workflows/check.yml`).
5. 화면이 바뀌었으면 사람이 눈으로 볼 항목을 알려준다. 자동 테스트는 화면을 확인하지 못한다.
6. 구조나 파일이 바뀌었으면 `docs/MAP.md` 도, 기능이나 조작이 바뀌었으면 `README.md` 도 고친다.

## 명령

| 명령 | 하는 일 |
|---|---|
| `./scripts/check.sh` | 빌드 + 회귀 테스트. 로그는 `.build/check.log` |
| `./scripts/check.sh --install` | 통과하면 `/Applications` 에 설치하고 실행. **사용자가 요청할 때만** |
| `./scripts/build-app.sh` | 빌드만 (`dist/Dallang.app`) |
| `./scripts/package-dmg.sh` | 검사한 뒤 나눠 줄 DMG와 업데이트 목록 만들기. 올리지는 않는다 |
| `./scripts/test-update.sh` | 이 Mac에서만 가짜 새 버전으로 업데이트를 시험한다. Dallang을 잠깐 껐다 켠다. **사용자가 요청할 때만** |
| `python3 -I Tests/DallangTests/run-regression.py --manifest` | 소스 전체의 해시. 다른 에이전트와 같은 코드를 보는지 확인할 때 |

키체인에 `Dallang Dev`(예전 이름 `Atoll Dev` 도 됨) 라는 코드 서명 인증서(자체 서명)가 있으면 그것으로 서명한다. 없으면 임시 서명이라
빌드할 때마다 손쉬운 사용 같은 권한을 다시 허용해야 한다.

## 사용자에게 먼저 물어볼 것

- 커밋, 푸시, 파일 삭제, 앱 설치, GitHub Releases에 올리기. 원격 저장소가 `rutmehta/Atoll` 이면 **절대 푸시하지 않는다**.
- 새 권한 요청, 새 외부 서버 연결, 새 패키지 추가
- 관리자 권한이 필요한 일. `sudo`, `pmset`, `/etc/sudoers.d` 를 직접 실행하거나 고치지 않는다.

## 하지 말 것

- `~/.codex/auth.json`, Claude 로그인 정보, 키체인, 실제 대화 기록을 열거나 출력하지 않는다.
- 테스트에서 실제 홈 폴더, 실제 계정, 실제 API를 쓰지 않는다. 테스트는 임시 폴더로 격리돼 있다.
- 토큰이나 개인 경로를 코드, 로그, 문서에 남기지 않는다.
- 업데이트 서명 열쇠의 **비밀 부분**은 묻거나 읽거나 화면에 내보내지 않는다. 다룰 수 있는 것은 공개 부분뿐이다.

## 새 버전 배포

앱은 하루 한 번 GitHub Releases의 `appcast.xml` 을 보고 새 버전을 알아본다(Sparkle, `App/AppUpdater.swift`).
업데이트 파일과 목록 모두 서명이 맞아야 설치된다.

1. `Resources/Info.plist` 의 `CFBundleShortVersionString` 과 `CFBundleVersion` 을 올린다. 빌드 번호는 반드시 커져야 한다.
2. `docs/releases/<버전>.md` 에 바뀐 점을 적는다. 업데이트 창에 그대로 보인다.
3. `./scripts/package-dmg.sh` 를 실행한다. 키체인 접근을 물으면 사용자가 허용한다.
4. 커밋하고 푸시한 뒤, 태그 `v<버전>` 으로 `dist/release` 의 두 파일을 함께 올린다. 사용자 승인을 받는다.

서명 열쇠는 만든 사람의 키체인에 계정 이름 `dallang` 으로 한 번만 만든다
(`.build/artifacts/sparkle/Sparkle/bin/generate_keys --account dallang`). 공개 부분을 `SUPublicEDKey` 에 적는다.
Developer ID가 없어서 **열쇠를 바꿀 방법이 없다.** 잃어버리면 이미 받은 사람은 새 버전을 직접 받아야 하고,
새어 나가면 남이 업데이트를 보낼 수 있다.

## 이유가 있는 동작 (바꾸지 말 것)

겉으로 이상해 보여도 실제 문제를 겪고 정한 것이다. 바꿔야 한다면 먼저 사용자와 상의한다.

- **노치 숨기기는 투명 처리로 한다** (`NotchPanel.setHidden`). `orderOut` 으로 숨기면 다시 나타날 때
  한 데스크탑에만 붙어 다른 화면에서 사라진다.
- **창 너비도 화면 안에서 최대 크기로 고정한다** (`NotchWidth.panelSize`). 창이 내용보다 늦게 바뀌면 가장자리가 번쩍인다.
  너비 슬라이더는 노치 밖(설정 창)에 둔다. 노치 안에 두면 넓어질 때 손잡이가 마우스에서 밀려나 값이 널뛴다.
- **열린 창의 높이는 고정이다** (`NotchViewModel.maxOpenHeight`). 열린 채로 창 크기를 바꾸면
  닫혔다 다시 열리는 것처럼 보인다.
- **마우스는 노치 위에서만 받는다** (`updateMousePassThrough`). 아니면 뒤쪽 앱의 클릭을 삼킨다.
- **볼륨** (`HUDVolumeManager`): AirPods 지연 보정, 0%에서 음소거와 올릴 때 복원, 좌우 밸런스,
  가상 오디오 기기, DisplayLink 처리를 유지한다. 지원 종료 경고가 나오는 `AudioHardwareService…` 도
  이 때문에 남겨 뒀다. 여러 기기에서 확인하기 전에는 교체하지 않는다.
- **노치가 안 보이면 볼륨·밝기 키를 macOS에 넘긴다** (`MediaKeyInterceptor.notchHidden`).
- **설정의 스위치는 직접 그린다** (`NotchSwitchStyle`). macOS 기본 스위치는 창이 키보드 입력을 받지 않으면
  회색이 되는데, 노치는 쓰던 앱의 입력을 빼앗지 않으려고 대부분 그 상태로 있다.
- **설정은 일부러 적게 둔다**. 모서리, 테두리 빛, 강조 색, 그라데이션, 여는 지연 시간, 높이, 미디어 앱 고르기,
  세션 비활성 기준은 가장 잘 맞는 값으로 고정했다. 다시 설정으로 만들지 않는다. 비슷한 알림은 스위치 하나로 묶는다.
- **스크롤은 묶어서 처리한다** (`ScrollWheelAdjust`). 이벤트마다 볼륨을 쓰면 밀린다.
- **사용량은 설치된 Claude Code와 Codex에 물어본다** (`ClaudeUsageClient`, `CodexUsageClient`). 키체인이나
  `auth.json` 을 직접 읽는 방식으로 되돌리지 않는다. 오류 문구에는 서버 응답이 섞일 수 있어 화면이나
  기록에 남기지 않는다. Claude Code의 `get_usage` 는 아직 실험 기능이라, 갑자기 "업데이트가 필요해요"만
  나오면 요청 형식이 바뀌었는지부터 본다.
- **훅 설치와 갱신은 사용자가 누를 때만 한다** (`AgentHookInstaller`). 다른 설정의 바이트를 보존하고,
  링크나 직접 고친 파일은 건드리지 않는다.
- **훅이 보내는 것은 상태 정보뿐이다** (`AgentHookScript`). 프롬프트와 답변은 보내지 않는다.
  스크립트를 고치면 이전 버전의 해시를 `legacyHashes` 에 더해야 기존 사용자가 갱신할 수 있다.
- **대화 기록은 정해진 폴더에서만 읽는다** (`TranscriptFile`). 링크를 따라가지 않는다.
- **`Sources/MediaRemoteAdapter` 는 외부 코드다**. 고치지 말고, 바꿀 때는 그 폴더의 README에 적힌 방법을 따른다.
- **훅은 macOS에 기본으로 있는 것만 쓴다** (`bash`, `perl`). `/usr/bin/python3` 은 개발 도구가 없는 Mac에서
  설치 창을 띄운다.
- **업데이트는 사용자가 눌러야 설치한다** (`AppUpdater`). 새 버전을 찾으면 창을 띄우지 않고 노치와 톱니바퀴 점으로만 알린다.
  `SUPublicEDKey` 가 없으면 업데이트 기능 전체가 꺼진다.
- **앱에 만든 사람의 폴더 경로를 남기지 않는다**. `build-app.sh` 가 지우고 `package-dmg.sh` 가 확인한다.
- **앨범 커버는 macOS가 준 그대로 보여준다**. 더 선명한 커버를 인터넷에서 찾는 기능은 일부러 뺐다.
  커버가 없는 사이트(넷플릭스)에서는 브라우저가 자기 로고를 보내므로 그때만 ▶ 로 바꾼다 (`MediaPlaybackState.isBrowserLogo`).
- **전체 화면은 창 크기와 데스크탑 종류를 함께 본다** (`FullscreenDetector`). 노치가 있는 화면에서는 전체 화면 창이
  노치 아래에서 시작해서, 크기만 보면 최대로 키운 창과 구별되지 않는다.
- **노치 창은 데스크탑이 아니라 전용 층에 둔다** (`Desktops.holdStill`). 모든 데스크탑에 보이게만 하면 스와이프할 때
  같이 밀린다. `orderFront` 를 부르면 층에서 빠지므로 그 뒤에 다시 `holdStill` 을 부른다.
- **앞뒤 순서가 필요하면 화면에 있는 창만 묻는다** (`WindowScene.now`). `.optionAll` 목록은 순서가 뒤섞여 있다.
- **안 보이는 영상 계속 그리기는 되돌리는 것까지가 기능이다** (`VideoWindows`). 창이 보이는 동안에만 걸 수 있고,
  재생이 끝나거나 Dock 미리보기와 ⌘Tab을 모두 끄거나 앱을 끌 때 되돌린다. 비정상 종료에 대비해 걸어 둔 창 번호를 저장한다.
- **이미지는 허용한 주소에서만 받는다** (`ArtworkDownload.allowed`).
- **권한은 사용자가 누른 뒤에만 묻는다** (`PermissionSetup`). 새로 설치하면 다운로드 폴더도 권한 화면에서
  허용하기 전에는 열어 보지 않는다. 거절한 기능은 꺼 두고, 손쉬운 사용은 마지막에 묻는다.
- **블루투스는 자동으로 시작하지 않는다**. 설정도 기본 꺼짐이다. 권한 창이 메인 스레드를 막기 때문이다.
- **고정 핀 버튼은 없다**. 노치를 꾹 누르면 고정된다. 버튼을 다시 넣지 않는다.

## 코드 방식

- Swift 5 언어 모드. 화면과 관련된 클래스는 `@MainActor`, 공용 객체는 `static let shared`.
- 파일 입출력, 프로세스 실행, 네트워크는 메인 스레드를 막지 않게 한다. 노치가 안 보일 때는 조회를 줄인다.
- 앱 문구는 한국어 해요체로 짧게 쓴다. 코드 주석은 영어이고, 무엇보다 **왜** 를 적는다.
- 화면은 macOS 제어 센터처럼 만든다. 크기와 색은 `UI/DesignSystem.swift` 와 주변 화면을 따른다.
- 열린 노치의 카드 안에서는 흰색 대신 `.ink` 를 쓴다(다크 모드는 흰색, 라이트 모드는 검정). 위쪽 사용량·정보 줄과 닫힌 노치는
  항상 검은 바탕이라 흰색을 그대로 쓴다.
- 새 정보나 기능은 설정에서 끌 수 있게 하고, 외부 서버를 쓰는 것은 기본으로 끈다.
- 계산 로직은 화면과 분리해 `Tests/DallangTests/Regression.swift` 에 검사를 더한다.
- `run-regression.py` 는 소스 문자열을 바꿔서 컴파일한다. `AgentUsageManager`, `AgentSessionStore`,
  `NotchAlertCoordinator`, `AgentNotifier`, `AgentHookInstaller`, `TerminalNotify` 를
  고쳐 테스트가 갑자기 깨지면 거기의 치환 규칙부터 본다. Swift 파일 이름은 폴더가 달라도 겹치면 안 된다.
