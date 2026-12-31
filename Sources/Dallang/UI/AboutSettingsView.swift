import AppKit
import SwiftUI

/// Settings → 정보: version, updates and how the notch is used.
struct AboutSettingsView: View {
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 52, height: 52)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dallang").font(.system(size: 16, weight: .semibold))
                        SettingsNote("버전 \(Self.version)")
                    }
                    Spacer(minLength: 12)
                    if updater.isAvailable, updater.newVersion == nil {
                        Button("업데이트 확인") { updater.check() }
                    }
                }
                if let version = updater.newVersion {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("새 버전 \(version)")
                            SettingsNote("무엇이 바뀌었는지 보고 업데이트할 수 있어요.")
                        }
                        Spacer(minLength: 12)
                        Button("업데이트") { updater.check() }
                            .buttonStyle(SettingsButtonStyle(prominent: true))
                    }
                }
                if updater.isAvailable {
                    DetailToggle("업데이트 자동 확인",
                                 detail: "하루 한 번 GitHub에 새 버전이 있는지 봐요. 있으면 톱니바퀴에 점이 뜨고, 설치는 직접 눌러야 해요.",
                                 isOn: Binding(get: { updater.checksAutomatically }, set: { updater.checksAutomatically = $0 }))
                }
            }
            Section("노치 사용법") {
                help("더블클릭", "잠자기 방지 켜고 끄기")
                help("스크롤", "잠자기 방지 시간 바꾸기")
                help("꾹 누르기", "연 채로 고정하기")
                help("⌥⌘N", "노치 숨기기, 다시 보이기")
            }
            Section {
                LabeledContent("소스 코드") {
                    Button("GitHub 열기") {
                        if let url = URL(string: "https://github.com/rlarbals1210/dallang") { NSWorkspace.shared.open(url) }
                    }
                }
                LabeledContent("Dallang 끄기") {
                    Button("종료", role: .destructive) { NSApp.terminate(nil) }
                }
            }
        }
    }

    private static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    private func help(_ gesture: String, _ result: String) -> some View {
        HStack(spacing: 10) {
            Text(gesture).frame(width: 76, alignment: .leading)
            Text(result).foregroundStyle(.secondary)
        }
    }
}
