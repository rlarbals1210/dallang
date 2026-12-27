import SwiftUI

/// Volume/brightness sections of Settings → 미디어·소리 (inside its Form).
struct HUDSettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var interceptor = MediaKeyInterceptor.shared
    @ObservedObject private var brightnessManager = HUDBrightnessManager.shared
    @AppStorage(SneakPeekCoordinator.showOnExternalChangeKey) private var showOnExternalChange = true

    var body: some View {
        Group {
            Section {
                DetailToggle("볼륨·밝기 표시를 노치로",
                             detail: "키보드로 볼륨·밝기를 바꾸면 macOS 팝업 대신 닫힌 노치 양옆에 보여요.",
                             isOn: replaceSystemHUDBinding)
                if settings.replaceSystemHUD {
                    accessibilityStatusRow
                    if interceptor.axStatus && interceptor.tapCreationFailed {
                        statusRow(
                            symbol: "exclamationmark.triangle.fill",
                            color: .orange,
                            text: "미디어 키 감지를 설치하지 못했어요. 설정을 껐다 켜거나 Dallang을 다시 실행해 보세요."
                        )
                    }
                }
                DetailToggle("다른 곳에서 바꿔도 표시",
                             detail: "에어팟, 다른 앱, 메뉴 막대로 볼륨을 바꿔도 노치에 보여요.",
                             isOn: $showOnExternalChange)
            } header: {
                Text("볼륨·밝기")
            }

            if !brightnessManager.isAvailable {
                Section {
                    statusRow(
                        symbol: "sun.max.trianglebadge.exclamationmark",
                        color: .secondary,
                        text: "이 Mac에서는 밝기 조절을 지원하지 않아 밝기 키는 시스템이 처리해요."
                    )
                }
            }
        }
        .onAppear {
            interceptor.refreshPermissionStatus()
        }
    }

    // MARK: - Bindings

    private var replaceSystemHUDBinding: Binding<Bool> {
        Binding(
            get: { settings.replaceSystemHUD },
            set: { enabled in
                settings.replaceSystemHUD = enabled
                if enabled && !interceptor.axStatus {
                    interceptor.requestPermission()
                } else {
                    interceptor.refreshPermissionStatus()
                }
            }
        )
    }

    // MARK: - Rows

    @ViewBuilder
    private var accessibilityStatusRow: some View {
        if interceptor.axStatus {
            statusRow(
                symbol: "checkmark.circle.fill",
                color: .green,
                text: "손쉬운 사용 권한 허용됨"
            )
        } else {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("미디어 키를 가로채려면 손쉬운 사용 권한이 필요해요")
                    .font(.system(size: 12))
                Spacer()
                Button("권한 허용…") {
                    interceptor.requestPermission()
                }
                Button("시스템 설정 열기") {
                    openAccessibilitySettings()
                }
            }
        }
    }

    private func statusRow(symbol: String, color: Color, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }
}
