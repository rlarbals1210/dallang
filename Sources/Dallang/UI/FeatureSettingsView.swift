import AppKit
import SwiftUI

/// Settings → 기능: the bigger features, each with what it needs. Off means
/// off: nothing runs and no permission is asked for.
struct FeatureSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject private var music = MusicManager.shared
    @ObservedObject private var keys = MediaKeyInterceptor.shared
    @ObservedObject private var brightness = HUDBrightnessManager.shared
    @ObservedObject private var downloads = DownloadMonitor.shared
    @AppStorage(DownloadMonitor.enabledKey) private var showDownloads = false
    @AppStorage(QuickActions.enabledKey) private var showQuickButtons = false
    @AppStorage(DockPreview.enabledKey) private var showDock = false
    @AppStorage(WindowSwitcher.enabledKey) private var showSwitcher = false

    var body: some View {
        Form {
            Section {
                FeatureRow("음악", symbol: "music.note", color: .systemPink, demo: .music,
                           detail: "노치를 열면 재생 중인 음악과 조절 버튼을 보여줘요.", isOn: $music.mediaEnabled)
                if !music.adapterResourcesAvailable {
                    WarningRow(text: "재생 정보 부품이 없어 Spotify와 음악 앱만 보여요")
                }
                if music.automationPermissionDenied {
                    WarningRow(text: "Spotify나 음악 앱을 읽을 권한이 꺼져 있어요", button: "설정 열기") {
                        music.openAutomationSettings()
                    }
                }
                FeatureRow("볼륨·밝기 표시", symbol: "speaker.wave.2.fill", color: .systemBlue, demo: .keys,
                           detail: "볼륨이나 밝기 키를 누르면 macOS 표시 대신 노치에 보여요.",
                           needs: "손쉬운 사용 권한", isOn: volumeKeys)
                if settings.replaceSystemHUD {
                    if !keys.axStatus {
                        WarningRow(text: "손쉬운 사용 권한이 필요해요", button: "설정 열기") {
                            if let url = URL(string: PermissionItem.mediaKeys.settingsLink) { NSWorkspace.shared.open(url) }
                        }
                    } else if keys.tapCreationFailed {
                        WarningRow(text: "키 입력을 받지 못했어요. 껐다 켜거나 Dallang을 다시 실행해 주세요.")
                    }
                    if !brightness.isAvailable {
                        SettingsNote("이 Mac의 밝기는 macOS가 직접 조절해요.")
                    }
                }
                FeatureRow("빠른 버튼", symbol: "square.grid.2x2.fill", color: .systemIndigo, demo: .quickButtons,
                           detail: "노치를 열면 다크 모드, 마이크 끄기, 화면 잠금 아이콘이 보여요. 마이크가 꺼져 있으면 닫힌 노치에 빨간 표시가 떠요.",
                           isOn: $showQuickButtons)
                FeatureRow("다운로드 진행", symbol: "arrow.down.circle.fill", color: .systemBrown, demo: .downloads,
                           detail: "다운로드 폴더에 받는 파일이 얼마나 왔는지 노치에 보여줘요.",
                           needs: "다운로드 폴더 권한", isOn: $showDownloads)
                if showDownloads, downloads.folderDenied {
                    WarningRow(text: "다운로드 폴더를 볼 수 없어요", button: "설정 열기") {
                        if let url = URL(string: PermissionItem.downloads.settingsLink) { NSWorkspace.shared.open(url) }
                    }
                }
                FeatureRow("Dock 미리보기", symbol: "dock.rectangle", color: .systemGray, demo: .dock,
                           detail: "Dock의 앱 아이콘에 마우스를 올리면 열린 창을 보여줘요. 창을 누르면 앞으로 나와요.",
                           needs: "손쉬운 사용 권한 · 화면 기록 권한", isOn: $showDock)
                if showDock {
                    LabeledContent("크기, 뜨는 속도, 권한") {
                        Button("설정 보기") { SettingsWindow.shared.pane = .dock }
                    }
                }
                FeatureRow("⌘Tab 창 전환", symbol: "macwindow.on.rectangle", color: .systemPurple, demo: .switcher,
                           detail: "⌘Tab을 누르면 앱 대신 열린 창을 모두 보여줘요. 끄면 macOS 기본으로 돌아가요.",
                           needs: "손쉬운 사용 권한 · 화면 기록 권한", isOn: $showSwitcher)
                if showSwitcher {
                    LabeledContent("모양, 권한") {
                        Button("설정 보기") { SettingsWindow.shared.pane = .switcher }
                    }
                    if !AXIsProcessTrusted() || !AppWindows.canCapture {
                        WarningRow(text: "아직 허용하지 않은 권한이 있어요", button: "권한 보기") {
                            SettingsWindow.shared.pane = .switcher
                        }
                    }
                }
            } header: {
                Text("쓰는 것만 켜 두세요")
            }
        }
        .onAppear { keys.refreshPermissionStatus() }
        .onChange(of: showDownloads) { _, _ in downloads.sync() }
        .onChange(of: showDock) { _, on in
            DockPreview.shared.sync()
            VideoWindows.shared.sync()
            if on { AppWindows.requestAccess() }
        }
        .onChange(of: showSwitcher) { _, on in
            WindowSwitcher.shared.sync()
            VideoWindows.shared.sync()
            if on { AppWindows.requestAccess() }
        }
        .onChange(of: showQuickButtons) { _, on in
            // Without the button there would be no way to turn them on again.
            if !on { MicrophoneMute.shared.shutdown() }
        }
    }

    private var volumeKeys: Binding<Bool> {
        Binding(
            get: { settings.replaceSystemHUD },
            set: { on in
                settings.replaceSystemHUD = on
                if on && !keys.axStatus {
                    keys.requestPermission()
                } else {
                    keys.refreshPermissionStatus()
                }
            }
        )
    }
}

/// One feature: what it does, what it needs, on or off.
struct FeatureRow: View {
    let title: String
    let symbol: String
    let color: NSColor
    let demo: FeatureDemo
    let detail: String
    /// Permissions, said before it is turned on.
    let needs: String?
    @Binding var isOn: Bool

    init(_ title: String, symbol: String, color: NSColor, demo: FeatureDemo, detail: String, needs: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.symbol = symbol
        self.color = color
        self.demo = demo
        self.detail = detail
        self.needs = needs
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 11) {
                SettingsBadge(symbol: symbol, color: Color(nsColor: color), size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    SettingsNote(detail)
                    if let needs {
                        Text("필요한 것: \(needs)")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .background(FeatureDemoArea(demo: demo))
    }
}
