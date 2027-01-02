<p align="center">
  <img src="docs/icon.png" width="128" alt="Dallang 아이콘">
</p>

<h1 align="center">Dallang · 달랑</h1>

<p align="center">MacBook 노치에 달랑 매달린 작고 가벼운 앱</p>

<p align="center">
  <img src="docs/screenshot.png" width="753" alt="열린 노치: Claude와 Codex의 남은 사용량, 일정·배터리·CPU·날씨, 재생 카드, 화면 밝기와 소리 조절">
</p>

평소에는 노치 옆에 필요한 것만 살짝 보여주고, 마우스를 올리면 열려요.
음악과 볼륨을 조절하고, Claude Code와 Codex의 남은 사용량을 보고, Mac이 잠들지 않게 할 수 있어요.

> **English:** Dallang is a small, light notch app for Apple Silicon MacBooks: media and quick controls,
> Claude Code and Codex usage, and keep-awake. The interface is in Korean only.
> It is based on [Atoll](https://github.com/rutmehta/Atoll) by Rut Mehta (MIT).

## 할 수 있는 것

**노치를 열면**
- 지금 재생 중인 곡과 앨범 커버, 재생 조절
- 볼륨, 밝기, 외장 모니터 밝기, 나이트 시프트, 소리 출력 기기
- Claude Code와 Codex의 5시간·주간 남은 사용량
- 다음 일정, 블루투스 기기 배터리, 날씨, CPU·GPU·온도·메모리·네트워크 (설정에서 따로 켤 수 있어요)
- 다운로드 진행, 마이크 끄기·다크 모드·화면 잠금 버튼 (설정에서 켤 수 있어요)

**노치가 닫혀 있을 때**
- 재생 중인 음악, 곧 시작하는 일정, Claude Code·Codex 작업 상태 (작업 상태는 기본 꺼짐)
- 맥을 잠그면 자물쇠가 보이고, 잠금을 풀면 체크로 바뀌어요
- 배터리, 한/영 전환, AI 사용량, 저장 공간 알림. 블루투스 기기 연결과 배터리 (기본 꺼짐)
- 오래 걸린 터미널 작업이 끝났을 때 알림
- 볼륨·밝기를 바꾸면 macOS 표시 대신 노치에 표시 (기본 꺼짐)

**Dock 미리보기** (기본 꺼짐)
- Dock의 앱 아이콘에 마우스를 올리면 열린 창을 보여주고, 누르면 그 창을 앞으로 가져와요. 다른 데스크탑과 전체 화면 창도 보여요
- 미리보기 안에서도 창이 움직여요. 전체 화면이나 다른 데스크탑에서 재생 중인 영상도 멈추지 않아요. 안 보이는 동안에도 영상을 계속 그려서, 재생 중에는 배터리를 더 써요

**⌘Tab 창 전환** (기본 꺼짐)
- `⌘Tab`을 누르면 앱 대신 열린 창을 모두 보여줘요. `Tab`, 화살표, 마우스로 고르고 `⌘`를 떼면 그 창으로 가요. `Esc`는 취소예요
- 모양은 **설정 → ⌘Tab 창 전환**에서 창 펼치기, 작은 그림, 앱별로 보기, 카드 넘기기, 창 더미 중에 골라요
- 고르는 중에 `Q`를 누르면 그 앱이 종료돼요. 저장하지 않은 내용이 있으면 앱이 먼저 물어봐요
- `⌘Tab`을 받으려면 키 입력을 지나쳐 봐야 해요. 어떤 키인지만 확인하고 저장하거나 보내지 않아요

**잠자기 방지**
- 켜 둘 시간을 정하거나, AI가 작업하는 동안과 다운로드하는 동안 자동으로 켜요
- 덮개를 닫아도 켜 둘 수 있어요. 뜨거워질 수 있으니 가방에 넣기 전에는 꺼 주세요

## 조작

| 동작 | 결과 |
|---|---|
| 노치에 마우스 올리기 | 열기 |
| 노치 더블클릭 | 잠자기 방지 켜기·끄기. 자동으로 켜져 있으면(초록 커피잔) 직접 켠 상태로 바뀌고, 한 번 더 하면 꺼져요 |
| 잠자기 방지가 켜져 있을 때 노치에서 스크롤 | 켜 둘 시간 바꾸기 |
| 노치 꾹 누르기 | 열린 채로 고정·해제 |
| `⌥⌘N` | 노치 숨기기·보이기 |
| 톱니바퀴 | 설정 창 열기 |
| 열린 노치의 버튼·정보에 마우스 올리기 | 잠시 뒤 짧은 설명 보기 |
| 설정 → 기능 | 음악, 볼륨·밝기 표시, 빠른 버튼, 다운로드 진행, Dock 미리보기, ⌘Tab 창 전환을 켜고 꺼요 |
| 설정 → 노치 → 모양 → 너비 | 노치를 열어 보여 주면서 너비를 바꿔요. 켜 둔 사용량과 설정 버튼이 들어갈 자리는 남겨 둬요 |

## 설치

Apple Silicon(M 시리즈) Mac과 macOS 14 이상이 필요해요.

1. [최신 버전 받기](https://github.com/rlarbals1210/dallang/releases/latest)에서 `Dallang-<버전>.dmg`를 내려받아요.
2. DMG를 열고 **Dallang**을 **Applications** 폴더로 끌어다 놓아요.
3. 응용 프로그램에서 Dallang을 열어요. 열 수 없다는 창이 뜨면 **완료**를 눌러 닫아요. **휴지통으로 이동**은 누르지 마세요.
4. **시스템 설정 → 개인정보 보호 및 보안**을 열고, 아래쪽 Dallang 옆의 **그래도 열기**를 눌러요. 보이지 않으면 3번을 다시 해 주세요.

3번과 4번은 처음 한 번만 하면 돼요. 유료인 Apple 개발자 등록을 하지 않아 Apple의 공증을 받지 못했기 때문에 뜨는 창이에요.
코드는 모두 여기에 공개돼 있고, 원하면 [직접 빌드](#직접-빌드하기)할 수 있어요.

처음 켜면 권한을 설명하는 화면이 떠요. 쓰고 싶은 기능만 켜 두고 **한 번에 허용**을 누르면 돼요.

**업데이트:** 새 버전이 나오면 노치에 알림이 뜨고 톱니바퀴에 파란 점이 생겨요. 설정 → 정보에서 **업데이트**를 누르세요.

## Claude Code와 Codex 연결

- **남은 사용량:** 설치되고 로그인된 Claude Code와 Codex에 물어봐요. Dallang은 로그인 정보를 읽지 않아요.
- **작업 상태와 완료 알림:** 설정 → AI에서 **연결**을 눌러야 동작해요. 이미 열려 있던 Claude Code와 Codex는 다시 시작해 주세요.

## 권한

쓰는 기능에 필요한 것만 허용하면 돼요. 나중에 바꾸려면 설정 → 권한을 여세요.

| 권한 | 쓰는 곳 |
|---|---|
| 손쉬운 사용 | 볼륨·밝기 키, Claude Desktop 작업 감지, Dock 미리보기, ⌘Tab 창 전환 |
| 화면 기록 | Dock 미리보기와 ⌘Tab의 창 모습 (둘 다 기본 꺼짐). 보여주는 동안과 데스크탑을 옮겨 갈 때 찍어 메모리에만 두고, 저장하지 않아요 |
| 캘린더 | 다음 일정 |
| 위치 | 지금 있는 곳의 날씨 (기본 꺼짐) |
| 블루투스 | 기기 연결 알림 (기본 꺼짐) |
| 다운로드 폴더 | 다운로드 진행 표시(기본 꺼짐), 다운로드하는 동안 자동으로 잠자기 방지. 받는 중인 파일만 확인해요 |
| 자동화 | 음악 앱과 Spotify 제어, 재생 중인 브라우저 탭과 터미널로 이동 |
| 알림 | AI 작업 완료와 응답 대기 알림 |
| 관리자 암호 | 덮개를 닫아도 켜 두기 권한을 설치하거나 제거할 때만 |

## 개인정보

- 프롬프트와 답변은 밖으로 보내지 않아요. 작업 상태를 확인하려고 이 Mac에 있는 대화 기록 파일을 읽어요.
- 날씨는 기본으로 꺼져 있어요. 켜면 약 1km로 뭉뚱그린 위치를 Open-Meteo에 보내고, 위치는 저장하지 않아요.
- 하루 한 번 GitHub에 새 버전이 있는지 확인해요. 설정 → 정보에서 끌 수 있어요.
- 밖으로 나가는 연결과 Mac에 남기는 파일은 [기능 지도](docs/MAP.md)에 모두 적혀 있어요.

## 지우기

앱을 지우기 전에 설정에서 설치한 것을 먼저 제거해 주세요.

1. 설정 → AI → 이름을 눌러 펼치기 → **연결 끊기** (Claude와 Codex 각각)
2. 설정 → 알림 → 터미널 작업 **제거**
3. 설정 → 잠자기 방지 → **권한 제거**
4. 설정 → 일반 → **로그인 시 열기** 끄기
5. Dallang을 종료하고 `/Applications/Dallang.app`과 `~/.dallang` 폴더를 휴지통에 넣기. 이 폴더에는 Dallang이 고치기 전의 설정 파일 백업도 들어 있어요

## 알아둘 점

- 화면은 한국어만 지원해요.
- Intel Mac에서는 확인하지 않았어요.
- macOS가 공개하지 않은 기능을 일부 써요. macOS가 업데이트되면 재생 정보나 밝기 조절이 멈출 수 있고, 같은 이유로 App Store에는 올릴 수 없어요.
- Claude Code의 사용량 조회는 아직 실험 기능이라 바뀔 수 있어요.

## 직접 빌드하기

macOS 15.6 이상과 Xcode 26 이상(또는 같은 버전의 Command Line Tools)이 필요해요. 터미널에서 실행하세요.

```bash
git clone https://github.com/rlarbals1210/dallang.git
cd dallang
./scripts/build-app.sh
cp -R dist/Dallang.app /Applications/
open /Applications/Dallang.app
```

<details>
<summary>빌드할 때마다 권한을 다시 물어본다면</summary>

서명 인증서가 없으면 빌드할 때마다 macOS가 다른 앱으로 봐요. 한 번만 만들어 두면 권한이 유지돼요.

1. **키체인 접근** 앱을 열고 메뉴에서 **인증서 지원 → 인증서 생성**을 눌러요.
2. 이름은 `Dallang Dev`, 유형은 **코드 서명**으로 만들어요.
3. 다시 빌드해서 설치해요.
</details>

직접 빌드한 앱도 새 버전을 확인해요. 업데이트를 누르면 여기서 배포하는 앱으로 바뀌니, 고쳐서 쓴다면 설정 → 정보에서 자동 확인을 꺼 두세요.

## 고치기

AI 에이전트와 함께 고치기 쉽게 문서를 갖춰 뒀어요. Claude Code나 Codex로 이 폴더를 열고 원하는 것을 말하면 돼요.

- [AGENTS.md](AGENTS.md): 지켜야 할 규칙과 이유
- [docs/MAP.md](docs/MAP.md): 어떤 기능이 어느 파일에 있는지
- `./scripts/check.sh`: 빌드와 자동 테스트를 한 번에 실행

## 만든 사람들

Dallang은 Rut Mehta가 만든 [Atoll](https://github.com/rutmehta/Atoll)을 바탕으로 만들었어요.

- 자동 업데이트: [Sparkle](https://sparkle-project.org) (MIT)
- 재생 정보: [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (Jonas van den Berg, [BSD 3-Clause](Sources/MediaRemoteAdapter/LICENSE))
- 날씨: [Open-Meteo](https://open-meteo.com) (CC BY 4.0)

Apple, Anthropic, OpenAI와 관련이 없는 개인 프로젝트예요.

## 라이선스

[MIT](LICENSE)
