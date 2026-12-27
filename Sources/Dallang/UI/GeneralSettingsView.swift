import AppKit
import SwiftUI

/// Settings → 일반.
struct GeneralSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var launchAtLogin = false
    @State private var showsHelp = false
    @State private var confirmsReset = false

    var body: some View {
        Form {
            Section("열기") {
                ChoiceRow("여는 방법", selection: $settings.openOnHover,
                          options: [("마우스 올리기", true), ("클릭", false)])
                Toggle("햅틱 피드백", isOn: $settings.hapticFeedback)
            }
            Section("디스플레이") {
                ChoiceRow("표시할 디스플레이", selection: $settings.showOnExternalDisplays,
                          options: [("모두", true), ("맥북만", false)])
                ChoiceRow("전체 화면에서 가리기", selection: $settings.fullscreenHideMode,
                          options: [("영상만", "video"), ("항상", "always"), ("안 함", "never")])
            }
            Section("시스템") {
                Toggle("로그인 시 열기", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        if on != settings.launchAtLogin { settings.launchAtLogin = on }
                    }
                Toggle("메뉴 막대에 표시", isOn: $settings.showMenuBarIcon)
                LabeledContent("권한") {
                    Button("확인하기") { PermissionSetupWindow.shared.show() }
                }
                FoldRow("사용법", isOpen: $showsHelp) {
                    help("더블클릭", "잠자기 방지 켜고 끄기")
                    help("스크롤", "잠자기 방지 시간 바꾸기")
                    help("꾹 누르기", "연 채로 고정하기")
                    help("⌥⌘N", "노치 숨기기, 다시 보이기")
                }
                LabeledContent("전체 초기화") {
                    Button("초기화…") { withAnimation(SettingsMotion.bounce) { confirmsReset = true } }
                        .disabled(confirmsReset)
                }
                if confirmsReset {
                    InlineConfirm(text: "모양과 표시, 알림을 처음 상태로 되돌려요. 권한이 필요한 기능과 AI 연결은 그대로 둬요.",
                                  action: "초기화") {
                        withAnimation(SettingsMotion.bounce) { confirmsReset = false }
                    } onConfirm: {
                        reset()
                        withAnimation(SettingsMotion.bounce) { confirmsReset = false }
                    }
                }
            }
            Section {
                LabeledContent {
                    Button("종료", role: .destructive) { NSApp.terminate(nil) }
                } label: {
                    Text("Dallang \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = settings.launchAtLogin }
    }

    private func help(_ gesture: String, _ result: String) -> some View {
        HStack(spacing: 10) {
            Text(gesture).frame(width: 60, alignment: .leading)
            Text(result).foregroundStyle(.secondary)
        }
    }

    /// Features behind a permission stay as they are: turning them off here
    /// would only make the user find and allow them again.
    private func reset() {
        settings.openOnHover = true
        settings.hapticFeedback = true
        settings.showOnExternalDisplays = true
        settings.fullscreenHideMode = "video"
        settings.showMenuBarIcon = false
        settings.backgroundStyle = DS.widgetStyleTag
        settings.openWidth = 760
        settings.mediaLiveActivity = true
        settings.agentsLiveActivity = false
        settings.batteryLiveActivity = true
        settings.agentsNotify = true
        MusicManager.shared.mediaEnabled = true
        AwakeManager.shared.keepDisplayOn = false
        AwakeManager.shared.autoForAgents = true
        let defaults = UserDefaults.standard
        for key in [NotchInfoItem.batteryKey, NotchInfoItem.systemKey, InputSourceMonitor.enabledKey,
                    UsageLimitMonitor.enabledKey, StorageMonitor.enabledKey] {
            defaults.removeObject(forKey: key)
        }
    }
}
