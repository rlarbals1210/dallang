# 기능 지도

경로는 `Sources/Dallang/` 기준이다.

## 고치고 싶은 것 → 파일

### 노치
| 고치고 싶은 것 | 파일 |
|---|---|
| 열린 노치의 배치, 사용량 표시, 톱니바퀴 | `UI/OpenNotchView.swift` |
| 닫힌 노치 양옆에 보이는 것, 커피잔 | `UI/ClosedNotchView.swift` |
| 모양, 배경, 더블클릭·꾹 누르기·스크롤 | `UI/NotchRootView.swift` |
| 열고 닫는 타이밍, 최소 너비·고정 창 크기 계산(NotchWidth) | `Core/NotchViewModel.swift` |
| 창 위치, 숨기기, 마우스 통과 | `Core/NotchPanel.swift` |
| 화면별 노치 크기, 가상 노치 | `Core/NotchGeometry.swift` |
| 전체화면 감지 | `Core/FullscreenDetector.swift` |
| ⌥⌘N, 메뉴 막대, 앱 시작 순서 | `App/AppDelegate.swift` |
| 새 버전 확인과 업데이트 | `App/AppUpdater.swift`, 알림 점은 `UI/OpenNotchView.swift` |
| DMG 안에서 열었을 때 옮기라는 안내 | `Features/Setup/InstallLocation.swift` |
| 처음 실행할 때의 권한 화면, 설정의 권한 페이지 | `Features/Setup/PermissionSetup.swift`, `Features/Setup/PermissionSetupView.swift`, `Features/Setup/PermissionSettingsView.swift` |
| 색, 유리 카드, 버튼 느낌, 설정 스위치 | `UI/DesignSystem.swift`, `UI/NotchButtonStyle.swift`, `UI/NotchSwitchStyle.swift` |

### 설정
| 고치고 싶은 것 | 파일 |
|---|---|
| 열린 노치 설명 상자, 표시 시점과 위치 | `UI/NotchHelp.swift`, `UI/NotchRootView.swift` |
| 설정 창, 왼쪽 목록의 순서와 이름 | `UI/SettingsRootView.swift` |
| 페이지 안의 탭(가운데 알약, 흐르는 제목, 스와이프로 넘기기) | `UI/SettingsTabStrip.swift` |
| 스와이프 판단 | `UI/HorizontalSwipe.swift` |
| 선택 버튼, 펼치는 줄, 확인, 경고 줄 | `UI/SettingsControls.swift` |
| 탄력 있는 움직임, 버튼 모양 | `UI/SettingsMotion.swift` |
| 일반, 전체 초기화 | `UI/GeneralSettingsView.swift` |
| 기능(큰 기능 켜고 끄기, 필요한 권한) | `UI/FeatureSettingsView.swift` |
| 기능에 마우스를 올리면 뜨는 설명 애니메이션 | 카드는 `UI/FeatureDemo.swift`, 그림은 `UI/FeatureDemoScenes.swift` |
| 노치(모양, 열렸을 때, 닫혔을 때), 너비 미리 보기 | `UI/NotchSettingsView.swift` |
| 정보(버전, 업데이트, 사용법) | `UI/AboutSettingsView.swift` |
| 알림 | `Features/Alerts/AlertSettingsView.swift` |
| 잠자기 방지 | `Features/Awake/AwakeSettingsView.swift` |
| AI(연결, 문제 해결) | `Features/AgentsUI/AgentsSettingsView.swift` |
| 공통 설정값 저장 | `Core/SettingsStore.swift` |

### 기능
| 고치고 싶은 것 | 파일 |
|---|---|
| 다음 일정·배터리·날씨·맥 상태 줄, 이전 설정 옮기기 | `Features/Info/NotchInfoRow.swift` |
| CPU·메모리 측정 | `Features/Info/SystemLoadMonitor.swift` |
| GPU·온도·네트워크 측정 | `Features/Info/SystemSensors.swift` |
| 다운로드 진행 찾기 | `Features/Downloads/DownloadMonitor.swift` |
| 다운로드 진행 화면 (열린·닫힌 노치) | `Features/Downloads/DownloadViews.swift` |
| 다크 모드 바꾸기, 화면 잠금 버튼, 닫힌 노치의 마이크 표시 (다크 모드·마이크 버튼 자리는 `QuickControlsView.swift`) | `Features/HUD/QuickButtons.swift` |
| 마이크 모두 끄기, 되돌리기 | `Features/HUD/MicrophoneMute.swift` |
| Dock 미리보기: 아이콘 알아채기, 띄우기 | `Features/Dock/DockPreview.swift`, 자리와 줄 나누기는 `Features/Dock/DockPreviewLayout.swift` |
| Dock 미리보기 모양, 설정 화면 | `Features/Dock/DockPreviewView.swift`, `Features/Dock/DockSettingsView.swift` |
| 다른 앱의 창 목록, 앞으로 가져오기 | `Features/Windows/AppWindows.swift` |
| 다른 데스크탑과 전체 화면 창 찾기, 넘어가기 | `Features/Windows/Desktops.swift` |
| 창 모습 찍기, 미리보기에서 움직이기 | `Features/Windows/WindowPictures.swift` |
| 안 보이는 영상도 계속 그리게 하기 | `Features/Windows/VideoWindows.swift` |
| ⌘Tab: 키 받기 | `Features/Switcher/SwitcherKeys.swift` |
| ⌘Tab: 창 모으기, 열고 닫기 | `Features/Switcher/WindowSwitcher.swift` |
| ⌘Tab: 모양마다 창이 서는 자리 | `Features/Switcher/SwitcherStyle.swift`, 순서와 줄 나누기는 `Features/Switcher/SwitcherLayout.swift` |
| ⌘Tab: 그리기 | `Features/Switcher/SwitcherView.swift` |
| ⌘Tab: 설정 화면, 움직이는 작은 그림 | `Features/Switcher/SwitcherSettingsView.swift`, `Features/Switcher/SwitcherStage.swift` |
| 잠금 화면의 자물쇠 | `Features/LockScreen/LockNotch.swift` |
| 날씨 | `Features/Info/WeatherService.swift`, `Features/Info/WeatherReading.swift` |
| 캘린더 | `Features/CalendarWidget/CalendarManager.swift` |
| 잠자기 방지, 덮어도 깨어 있기 | `Features/Awake/AwakeManager.swift`, 시간 계산은 `Features/Awake/AwakeTime.swift` |
| 볼륨 | `Features/HUD/HUDVolumeManager.swift` |
| 밝기, 외장 모니터 | `Features/HUD/HUDBrightnessManager.swift`, `Features/HUD/ExternalDisplayManager.swift` |
| 볼륨·밝기 키 | `Features/HUD/MediaKeyInterceptor.swift` |
| 볼륨·밝기 막대 | `Features/HUD/HUDWingView.swift`, `Features/HUD/SneakPeekCoordinator.swift` |
| 빠른 조절 카드 | `Features/HUD/QuickControlsView.swift` |
| 소리 출력 기기 | `Features/HUD/AudioOutputManager.swift` |
| 지금 재생 중 | `Features/Media/MusicManager.swift`, 카드는 `Features/Media/MediaPlayerCard.swift` |
| 재생 중인 브라우저 탭으로 이동 | `Features/Media/BrowserTab.swift` |
| Spotify 예비 방식의 커버 내려받기 | `Features/Media/ArtworkDownload.swift` |
| 맥 배터리, 블루투스 | `Features/SystemEvents/BatteryMonitor.swift`, `Features/SystemEvents/BluetoothMonitor.swift` |
| 이어폰 배터리 | `Features/SystemEvents/BluetoothBatteryService.swift`, `Features/HUD/HeadphoneBatteryWatcher.swift` |
| 알림 순서와 모양 | `Features/Alerts/NotchAlertCoordinator.swift` |
| 사용량 한도·변화 알림 | `Features/Alerts/UsageLimitMonitor.swift` |
| 터미널 완료, 한/영, 저장 공간 알림 | `Features/Alerts/TerminalNotify.swift`, `Features/Alerts/InputSourceMonitor.swift`, `Features/Alerts/StorageMonitor.swift` |

### AI 에이전트
| 고치고 싶은 것 | 파일 |
|---|---|
| 사용량을 언제 조회하고 실패하면 어떻게 할지 | `Features/AgentsUI/AgentUsageManager.swift` |
| 설치된 Claude Code·Codex에 사용량 물어보기 | `Features/AgentsUI/ClaudeUsageClient.swift`, `CodexUsageClient.swift`, 공통 부분은 `UsageCLI.swift` |
| 작업 중·승인 필요 판단 | `Features/Agents/AgentActivityEvaluator.swift` |
| 세션 목록과 생존 확인 | `Features/Agents/AgentSessionStore.swift` |
| 훅 설치·백업 / 훅 내용 | `Features/Agents/AgentHookInstaller.swift` / `Features/Agents/AgentHookScript.swift` |
| 훅이 보낸 정보 받기 | `Features/Agents/AgentSocketServer.swift` |
| 대화 기록 읽기 | `Features/Agents/AgentTranscriptTailer.swift` |
| Claude Desktop 작업 감지 | `Features/Agents/ClaudeDesktopActivity.swift` |
| macOS 알림 | `Features/Agents/AgentNotifier.swift` |

## 정보가 흐르는 길

```
Claude Code / Codex ─ 훅 ─→ ~/.dallang/events.sock ─→ AgentSocketServer ─┐
대화 기록 파일 ────────────→ AgentTranscriptTailer ────────────────────┤
                                                                       ↓
                                  AgentSessionStore ← AgentActivityEvaluator
                                     ├→ 노치 표시(작업 중, 승인 필요)
                                     ├→ AwakeManager(작업 중 잠자기 방지)
                                     ├→ AgentUsageManager(작업이 끝나면 사용량 갱신)
                                     └→ AgentNotifier(macOS 알림)

볼륨·밝기 키 → MediaKeyInterceptor → HUDVolumeManager / HUDBrightnessManager → SneakPeekCoordinator → 닫힌 노치
배터리·블루투스·사용량·저장 공간 → NotchAlertCoordinator → 닫힌 노치
```

## 자주 하는 작업

**열린 노치에 정보 하나 추가**
1. `NotchInfoItem` 에 설정 키를 더한다. 기본값은 꺼짐.
2. `NotchInfoRow.swift` 에 작은 View를 만들고 `NotchInfoRow` 에 넣는다.
3. `NotchSettingsView.swift` 의 "열렸을 때" 에 스위치를 더한다.
4. 값을 가져오는 코드는 새 파일로 나누고, 노치가 열려 있을 때만 일하게 한다.

**설정 페이지 추가**: `SettingsPane` 에 case를 더하고 이름·색·아이콘과 `groups` 를 채운 뒤 `SettingsPaneContent` 에 화면을 연결한다.

**켜고 끄는 큰 기능 추가**: `FeatureSettingsView` 에 `FeatureRow` 를 더한다. 기본은 꺼짐이고, 필요한 권한과 인터넷 연결을 `needs` 에 적는다.
`FeatureDemo` 에 설명 애니메이션도 하나 더한다. 그림은 시간만 보고 그리고, 사용자의 실제 창이나 음악은 쓰지 않는다.

**닫힌 노치 알림 추가**: `NotchAlertCoordinator.shared.show(NotchAlert(...), duration:)` 을 부른다. 화면에는 아이콘과 `value`
하나만 보이므로 아이콘만 보고도 무엇인지 알 수 있게 고른다. `title` 과 `detail` 은 VoiceOver가 읽는다.
켜고 끄는 스위치를 `AlertSettingsView` 에 둔다.

## 앱 밖에 남기는 것

| 위치 | 언제 | 지우는 곳 |
|---|---|---|
| `~/.dallang/` | 실행하면 소켓, 훅을 설치하면 스크립트, 훅이나 터미널 알림을 설치·제거하면 이전 파일의 백업(종류마다 최근 3개) | 훅은 설정 → AI. 백업은 폴더를 직접 지움 |
| `~/.claude/settings.json`, `~/.codex/hooks.json` | 훅을 설치할 때 | 설정 → AI → 이름을 눌러 펼치기 → 연결 끊기 |
| `~/.zshrc` | 터미널 알림을 설치할 때 | 설정 → 알림 → 터미널 작업 |
| `/etc/sudoers.d/dallang-pmset` | 덮개를 닫아도 켜 두기 권한을 설치할 때 | 설정 → 잠자기 방지 → 권한 제거 |
| `UserDefaults` (`io.github.rlarbals1210.dallang`) | 설정 저장 | — |

## 외부로 나가는 연결

| 상대 | 보내는 것 | 끄는 곳 |
|---|---|---|
| (설치된 Claude Code와 Codex가 연결) | 사용량 조회. Dallang은 두 프로그램에 묻기만 하고 로그인 정보를 읽지 않는다 | 설정 → AI → 이름을 눌러 펼치기 → 사용량 표시 |
| `github.com` | 하루 한 번 새 버전 확인(지금 버전이 요청에 포함된다)과 업데이트 내려받기 | 설정 → 정보 → 업데이트 자동 확인 |
| `api.open-meteo.com` | 약 1km로 뭉뚱그린 현재 위치. 저장하지 않음 | 설정 → 노치 → 열렸을 때 → 날씨 (기본 꺼짐) |
| Spotify 이미지 서버 | 앨범 커버 주소. macOS에서 재생 정보를 못 받아 AppleScript로 Spotify를 읽을 때만 | 설정 → 기능 → 음악 |

## 비공개 macOS 기능

macOS가 바뀌면 멈출 수 있다. 없으면 조용히 꺼지게 만들어져 있으니 그 동작을 유지한다.

- 밝기: `DisplayServices` · 나이트 시프트: `CoreBrightness` · 외장 모니터 밝기: `IOAVService`
- 지금 재생 중: `Sources/MediaRemoteAdapter`(외부 코드, perl로 실행). `Features/Media/MediaAdapterTransport.swift` 가 실행하고 `MediaFeed.swift` 가 읽는다. 실패하면 AppleScript로 Spotify·음악 앱만 읽는다.
