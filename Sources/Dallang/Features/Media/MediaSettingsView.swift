import SwiftUI

/// Media sections of Settings → 미디어·소리 (placed inside its Form).
struct MediaSettingsView: View {
    @ObservedObject private var manager = MusicManager.shared

    var body: some View {
        Group {
            Section("지금 재생 중") {
                DetailToggle("미디어 카드 표시",
                             detail: "열린 노치 왼쪽에 지금 재생 중인 곡을 보여줘요.",
                             isOn: $manager.mediaEnabled)

                Picker("미디어 소스", selection: Binding(
                    get: { manager.sourceFilter },
                    set: { manager.sourceFilter = $0 }
                )) {
                    ForEach(MediaSourceFilter.allCases) { filter in
                        Text(filter.displayName).tag(filter)
                    }
                }
                .disabled(!manager.mediaEnabled)

                DetailToggle("소리 막대 애니메이션",
                             detail: "닫힌 노치에서 재생 중일 때 오른쪽에 움직이는 막대를 보여줘요.",
                             isOn: $manager.showVisualizer)
                    .disabled(!manager.mediaEnabled)
            }

            // Only when something needs attention.
            if !manager.adapterResourcesAvailable || manager.automationPermissionDenied {
            Section("문제") {
                if !manager.adapterResourcesAvailable {
                    statusRow(
                        ok: false,
                        okText: "",
                        failText: "재생 정보 모듈이 없어 Spotify·음악 앱만 인식해요"
                    )
                }
                if manager.automationPermissionDenied {
                    HStack {
                        statusRow(
                            ok: false,
                            okText: "",
                            failText: "Spotify / 음악 앱의 자동화 권한이 거부됨"
                        )
                        Spacer()
                        Button("설정 열기") {
                            manager.openAutomationSettings()
                        }
                        .controlSize(.small)
                    }
                }
            }
            }
        }
    }

    private func statusRow(ok: Bool, okText: String, failText: String) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(ok ? Color.green.opacity(0.85) : Color.orange.opacity(0.9))
                .frame(width: 7, height: 7)
            Text(ok ? okText : failText)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}
