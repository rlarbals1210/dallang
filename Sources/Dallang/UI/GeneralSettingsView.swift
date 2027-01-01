import AppKit
import SwiftUI

/// Settings → 일반.
struct GeneralSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var login = SettingsStore.LoginState(.notRegistered)
    @State private var confirmsReset = false

    var body: some View {
        Form {
            Section("열기") {
                ChoiceRow("여는 방법", selection: $settings.openOnHover,
                          options: [("마우스 올리기", true, "마우스를 노치에 올리면 열려요."),
                                    ("클릭", false, "노치를 클릭해야 열려요.")])
                DetailToggle("햅틱 피드백", detail: "노치를 열 때 트랙패드로 반응을 느낄 수 있어요.", isOn: $settings.hapticFeedback)
            }
            Section("디스플레이") {
                ChoiceRow("표시할 디스플레이", selection: $settings.showOnExternalDisplays,
                          options: [("모두", true, "외장 디스플레이에도 노치를 보여줘요."),
                                    ("맥북만", false, "맥북의 내장 화면에만 노치를 보여줘요.")])
                ChoiceRow("전체 화면에서 가리기", selection: $settings.fullscreenHideMode,
                          options: [("영상만", "video", "전체 화면으로 영상을 볼 때 노치를 숨겨요."),
                                    ("항상", "always", "전체 화면 앱에서는 노치를 숨겨요."),
                                    ("안 함", "never", "전체 화면에서도 노치를 보여줘요.")])
            }
            Section("시스템") {
                DetailToggle("로그인 시 열기", detail: "맥에 로그인하면 Dallang을 자동으로 열어요.",
                             isOn: Binding(get: { login.enabled }, set: { login = settings.setLaunchAtLogin($0) }))
                if let note = login.note { WarningRow(text: note) }
                DetailToggle("메뉴 막대에 표시", detail: "메뉴 막대에서도 노치를 열거나 숨길 수 있어요.", isOn: $settings.showMenuBarIcon)
            }
            Section {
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
        }
        .onAppear { login = settings.loginState }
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
        NotchInfoItem.resetSystem(defaults)
        MicrophoneMute.shared.shutdown()
        for key in [NotchInfoItem.batteryKey, QuickActions.enabledKey, InputSourceMonitor.enabledKey,
                    UsageLimitMonitor.enabledKey, StorageMonitor.enabledKey, LockNotch.enabledKey] {
            defaults.removeObject(forKey: key)
        }
    }
}
