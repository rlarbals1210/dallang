import SwiftUI

/// Settings → 알림: one switch for each thing Dallang tells you about.
struct AlertSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject private var bluetooth = BluetoothMonitor.shared
    // Off until chosen: turning it on is what asks for the Bluetooth permission.
    @AppStorage(BluetoothBatteryService.enabledKey) private var bluetoothAlert = false
    @AppStorage(InputSourceMonitor.enabledKey) private var inputSourceAlert = true
    @AppStorage(StorageMonitor.enabledKey) private var storageAlert = true
    @AppStorage(UsageLimitMonitor.enabledKey) private var usageAlert = true

    var body: some View {
        Form {
            Section("기기") {
                Toggle("배터리", isOn: $settings.batteryLiveActivity)
                    .notchHelp("충전기 연결과 분리, 완충, 저전력 모드 변경과 배터리 20%, 10% 이하을 알려줘요.")
                DetailToggle("블루투스 기기", detail: "연결되면 남은 배터리도 보여요. 블루투스 권한이 필요해요.", isOn: $bluetoothAlert)
                    .notchHelp("블루투스 기기가 연결되거나 끊기면 알려줘요.")
                if bluetoothAlert, bluetooth.permissionDenied {
                    WarningRow(text: "블루투스 권한이 꺼져 있어요", button: "설정 열기") {
                        BluetoothMonitor.openBluetoothPrivacySettings()
                    }
                }
                Toggle("한/영 전환", isOn: $inputSourceAlert)
                    .notchHelp("키보드 입력 언어를 바꾸면 노치에 보여줘요.")
                Toggle("저장 공간 부족", isOn: $storageAlert)
                    .notchHelp("남은 공간이 20GB, 10GB 아래로 내려가면 알려줘요.")
            }
            Section("작업") {
                Toggle("AI 작업", isOn: $settings.agentsNotify)
                    .notchHelp("Claude Code와 Codex가 작업을 마치거나 답을 기다리면 알려줘요.")
                Toggle("AI 사용량", isOn: $usageAlert)
                    .notchHelp("5시간 사용량이 바뀌거나 20%, 5% 남으면 알려줘요. 다시 쓸 수 있을 때도 알려줘요.")
                TerminalNotifySettingsRow()
            }
        }
        .formStyle(.grouped)
        .onAppear { bluetooth.retryAfterPermissionChange() }
    }
}
