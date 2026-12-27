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
                    .help("충전기를 꽂거나 뺄 때, 다 찼을 때, 저전력 모드가 바뀔 때, 20%와 10% 아래로 내려갈 때")
                DetailToggle("블루투스 기기", detail: "연결되면 남은 배터리도 보여요. 블루투스 권한이 필요해요.", isOn: $bluetoothAlert)
                if bluetoothAlert, bluetooth.permissionDenied {
                    WarningRow(text: "블루투스 권한이 꺼져 있어요", button: "설정 열기") {
                        BluetoothMonitor.openBluetoothPrivacySettings()
                    }
                }
                Toggle("한/영 전환", isOn: $inputSourceAlert)
                Toggle("저장 공간 부족", isOn: $storageAlert)
                    .help("남은 공간이 20GB, 10GB 아래로 내려갈 때")
            }
            Section("작업") {
                Toggle("AI 작업", isOn: $settings.agentsNotify)
                    .help("Claude Code와 Codex가 작업을 마치거나 답을 기다릴 때")
                Toggle("AI 사용량", isOn: $usageAlert)
                    .help("5시간 사용량이 바뀔 때, 20%와 5% 남았을 때, 다시 쓸 수 있을 때")
                TerminalNotifySettingsRow()
            }
        }
        .formStyle(.grouped)
        .onAppear { bluetooth.retryAfterPermissionChange() }
    }
}
