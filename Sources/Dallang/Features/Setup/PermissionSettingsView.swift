import AppKit
import SwiftUI

/// Settings → 권한: every macOS permission Dallang can use, and for what.
struct PermissionSettingsView: View {
    @StateObject private var setup = PermissionSetup(fresh: false)

    var body: some View {
        Form {
            Section {
                ForEach(PermissionItem.allCases) { PermissionStateRow(item: $0, setup: setup) }
            } footer: {
                SettingsNote("쓰는 기능에 필요한 것만 허용하면 돼요. 허용한 권한을 거두려면 macOS 시스템 설정에서 꺼 주세요.")
            }
            Section {
                LabeledContent("처음 안내 화면") {
                    Button("다시 보기") { PermissionSetupWindow.shared.show() }
                }
            }
        }
        .task { await setup.follow() }
        .onDisappear { setup.cancel() }
    }
}

/// One permission: its name, what it is for, and whether it is allowed.
struct PermissionStateRow: View {
    let item: PermissionItem
    @ObservedObject var setup: PermissionSetup

    var body: some View {
        HStack(spacing: 11) {
            SettingsBadge(symbol: item.icon, color: item.color, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.permissionName)
                SettingsNote("\(item.uses)에 써요. \(item.purpose).")
            }
            Spacer(minLength: 12)
            state
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var state: some View {
        let used = PermissionSetup.isUsed(item)
        switch setup.status(item) {
        case .allowed:
            Label(used ? "허용됨" : "허용됨 · 안 쓰는 중", systemImage: "checkmark.circle.fill")
                .foregroundStyle(used ? Color.green : Color.secondary)
        case .asking:
            ProgressView().controlSize(.small)
        case .denied, .needsSwitch:
            Button("설정 열기") {
                if let url = URL(string: item.settingsLink) { NSWorkspace.shared.open(url) }
            }
        case .notAsked:
            if used {
                Button("허용하기") { setup.request(item) }
            } else {
                Text("안 쓰는 중").foregroundStyle(.secondary)
            }
        }
    }
}
