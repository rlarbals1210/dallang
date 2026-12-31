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
                DetailToggle("배터리", detail: "충전기를 꽂거나 뺄 때, 다 찼을 때, 저전력 모드가 바뀔 때, 20%와 10% 이하로 남으면 알려줘요.",
                             isOn: $settings.batteryLiveActivity)
                DetailToggle("블루투스 기기", detail: "연결되거나 끊기면 알려줘요. 연결될 때는 남은 배터리도 보여요. 블루투스 권한이 필요해요.",
                             isOn: $bluetoothAlert)
                if bluetoothAlert, bluetooth.permissionDenied {
                    WarningRow(text: "블루투스 권한이 꺼져 있어요", button: "설정 열기") {
                        BluetoothMonitor.openBluetoothPrivacySettings()
                    }
                }
                DetailToggle("한/영 전환", detail: "키보드 입력 언어를 바꾸면 노치에 보여줘요.", isOn: $inputSourceAlert)
                DetailToggle("저장 공간 부족", detail: "남은 공간이 20GB, 10GB 아래로 내려가면 알려줘요.", isOn: $storageAlert)
            }
            Section("작업") {
                DetailToggle("AI 작업", detail: "Claude Code와 Codex가 작업을 마치거나 답을 기다리면 알려줘요.", isOn: $settings.agentsNotify)
                DetailToggle("AI 사용량", detail: "5시간 사용량이 바뀌거나 20%, 5% 남으면 알려줘요. 다시 쓸 수 있을 때도 알려줘요.", isOn: $usageAlert)
                TerminalNotifySettingsRow()
            }
        }
        .onAppear { bluetooth.retryAfterPermissionChange() }
    }
}
