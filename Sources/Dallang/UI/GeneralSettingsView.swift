import AppKit
import SwiftUI

/// Settings → 일반.
struct GeneralSettingsView: View {
    @EnvironmentObject private var vm: NotchViewModel
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject private var updater = AppUpdater.shared
    @State private var login = SettingsStore.LoginState(.notRegistered)
    @State private var showsHelp = false
    @State private var confirmsReset = false

    var body: some View {
        Form {
            if let version = updater.newVersion {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("새 버전 \(version)")
                            SettingsNote("지금은 \(Self.version)이에요. 무엇이 바뀌었는지 보고 업데이트할 수 있어요.")
                        }
                        Spacer(minLength: 12)
                        Button("업데이트", action: update)
                            .buttonStyle(SettingsButtonStyle(prominent: true))
                    }
                }
            }
            Section("열기") {
                ChoiceRow("여는 방법", selection: $settings.openOnHover,
                          options: [("마우스 올리기", true, "마우스를 노치에 올리면 열려요."),
                                    ("클릭", false, "노치를 클릭해야 열려요.")])
                Toggle("햅틱 피드백", isOn: $settings.hapticFeedback)
                    .notchHelp("노치를 열거나 설정 탭을 넘길 때 트랙패드로 반응을 느낄 수 있어요.")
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
                Toggle("로그인 시 열기", isOn: Binding(
                    get: { login.enabled },
                    set: { login = settings.setLaunchAtLogin($0) }
                ))
                .notchHelp("맥에 로그인하면 Dallang을 자동으로 열어요.")
                if let note = login.note { WarningRow(text: note) }
                Toggle("메뉴 막대에 표시", isOn: $settings.showMenuBarIcon)
                    .notchHelp("메뉴 막대에서 Dallang을 조작할 수 있어요.")
                if updater.isAvailable {
                    DetailToggle("업데이트 자동 확인", detail: "하루 한 번 GitHub에 새 버전이 있는지 봐요. 설치는 직접 눌러야 해요.",
                                 isOn: Binding(get: { updater.checksAutomatically }, set: { updater.checksAutomatically = $0 }))
                        .notchHelp("새 버전이 있으면 톱니바퀴에 점이 떠요.")
                }
                LabeledContent("권한") {
                    Button("확인하기") {
                        vm.close() // it would cover the window
                        PermissionSetupWindow.shared.show()
                    }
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
                    HStack(spacing: 6) {
                        if updater.isAvailable { Button("업데이트 확인", action: update) }
                        Button("종료", role: .destructive) { NSApp.terminate(nil) }
                    }
                } label: {
                    Text("Dallang \(Self.version)")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { login = settings.loginState }
    }

    private static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    /// The update window is an ordinary one: close the notch so it isn't covered.
    private func update() {
        vm.close()
        updater.check()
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
        NotchInfoItem.resetSystem(defaults)
        for key in [NotchInfoItem.batteryKey, InputSourceMonitor.enabledKey,
                    UsageLimitMonitor.enabledKey, StorageMonitor.enabledKey] {
            defaults.removeObject(forKey: key)
        }
    }
}
