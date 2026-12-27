import SwiftUI
import AppKit

/// Settings pane for agent monitoring; the integrator adds it as a
/// section/tab of the settings window (standard light/dark window styling).
struct AgentsSettingsView: View {
    @ObservedObject private var installer = AgentHookInstaller.shared
    @ObservedObject private var usage = AgentUsageManager.shared
    @ObservedObject private var store = AgentSessionStore.shared

    // Same keys/defaults as Core/SettingsStore — the engine reads these.
    @AppStorage("agentsNotifyOnAttention") private var notifyOnAttention = true
    @AppStorage("agentsNotifyOnCompletion") private var notifyOnCompletion = true
    @AppStorage("agentsIdleCutoffMinutes") private var idleCutoffMinutes = 30.0

    var body: some View {
        Form {
            hooksSection
            notificationsSection
            sessionsSection
            if !usage.enabledProviders.isEmpty { accountsSection }
            advancedSection
        }
        .formStyle(.grouped)
        .onAppear {
            installer.refreshStatus()
        }
    }

    // MARK: Hooks

    private struct Confirmation {
        let title: String
        let detail: String
        let action: () -> Void
    }
    @State private var confirmation: Confirmation?

    private var hooksSection: some View {
        Section {
            ForEach(AgentProvider.allCases, id: \.self) { provider in
                hookRow(provider)
            }
            Menu {
                if installer.backups.isEmpty {
                    Text("저장된 설정 백업이 없어요")
                }
                ForEach(installer.backups) { backup in
                    Button(backup.provider.displayName + " · " + backup.date.formatted(date: .abbreviated, time: .standard)) {
                        confirmation = Confirmation(title: "설정 전체 복원",
                            detail: "\(backup.provider.displayName) 설정 전체를 \(backup.date.formatted()) 백업으로 되돌려요. 다른 앱의 설정도 바뀔 수 있어요. 현재 파일은 먼저 백업해요.") {
                            installer.restore(backup)
                        }
                    }
                    .disabled(installer.state(backup.provider) == .unmanaged)
                }
                Divider()
                Button("백업 폴더 열기") { NSWorkspace.shared.open(AgentHookInstaller.backupDirectory) }
                    .disabled(!FileManager.default.fileExists(atPath: AgentHookInstaller.backupDirectory.path))
            } label: { Label("백업 및 복원", systemImage: "clock.arrow.circlepath") }
            .menuStyle(.borderlessButton).buttonStyle(.automatic)
            if let confirmation {
                VStack(alignment: .leading, spacing: 8) {
                    Text(confirmation.detail).font(.callout).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("취소") { self.confirmation = nil }
                        Button(confirmation.title) {
                            self.confirmation = nil
                            confirmation.action()
                        }.buttonStyle(SettingsButtonStyle(prominent: true))
                    }
                }
            }
        } header: {
            Text("세션 훅")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("⋯에서 사용량 표시를 끄면 조회와 한도 알림도 멈춰요. 작업 감지와 잠자기 방지는 유지돼요.")
                ForEach(AgentProvider.allCases, id: \.self) { provider in
                    if installer.state(provider) == .unmanaged {
                        Text("\(provider.displayName) 설정 경로 또는 형식을 확인하세요. 링크된 파일을 해제하려면 원본 hooks에서 .dallang/dallang-hook.sh 항목만 지우세요.").foregroundStyle(.orange)
                    }
                    if store.transcriptWarnings.contains(provider) {
                        let key = provider == .claude ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME"
                        Text("\(provider.displayName) 기록을 열 수 없어요. \(key)와 폴더 권한을 확인하고 경로가 바뀌었다면 Dallang을 다시 시작하세요.").foregroundStyle(.orange)
                    }
                }
                if let error = installer.lastError { Text(error).foregroundStyle(.red) }
                if !store.socketActive {
                    Text("소켓이 연결될 때까지 훅이 동작하지 않아요. 다른 Dallang이 실행 중인지 확인하세요.").foregroundStyle(.orange)
                }
            }.font(.callout).foregroundStyle(.secondary)
        }
    }

    private func hookRow(_ provider: AgentProvider) -> some View {
        let state = installer.state(provider)
        let file = provider == .claude ? AgentHookInstaller.claudeSettingsURL : AgentHookInstaller.codexHooksURL
        let verb = state == .notInstalled ? "설치" : (state == .updateAvailable ? "업데이트" : "재설치")
        return HStack(spacing: 8) {
            ProviderBadge(provider: provider).accessibilityHidden(true)
            Text(provider.displayName)
            Spacer()
            statusChip(state)
            Menu {
                Toggle("사용량 표시", isOn: Binding(
                    get: { usage.isEnabled(provider) },
                    set: { usage.setEnabled($0, for: provider) }
                ))
                .toggleStyle(.automatic) // a checkmark, not the drawer's switch
                Divider()
                Button(verb) {
                    confirmation = Confirmation(title: verb,
                        detail: "\(provider.displayName)의 \(file.lastPathComponent)와 두 앱이 공유하는 훅 스크립트를 \(verb)해요. 변경 전 파일은 ~/.dallang/backups에 최대 3개씩 보관해요.") {
                        installer.install(provider)
                    }
                }.disabled(state == .unmanaged)
                Button("설정 폴더 열기") { NSWorkspace.shared.open(file.deletingLastPathComponent()) }
                Divider()
                Button("제거", role: .destructive) {
                    confirmation = Confirmation(title: "훅 제거",
                        detail: "\(provider.displayName)의 Dallang 훅만 제거해요. 기존 설정은 먼저 백업해요.") {
                        installer.uninstall(provider)
                    }
                }.disabled(state == .notInstalled || state == .unmanaged)
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 16)).frame(width: 25, height: 25)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .buttonStyle(.automatic)
            .accessibilityLabel(provider.displayName + " 옵션")
        }
    }

    private func statusChip(_ state: AgentHookInstallState) -> some View {
        let (label, color): (String, Color)
        switch state {
        case .updateAvailable: (label, color) = ("업데이트 가능", .orange)
        case .unmanaged: (label, color) = ("자동 관리 불가", .orange)
        case .installed: (label, color) = ("설치됨", .green)
        case .partial: (label, color) = ("확인 필요", .orange)
        case .notInstalled: (label, color) = ("설치 안 됨", .secondary)
        }
        return Text(label)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }

    // MARK: Notifications

    private var notificationsSection: some View {
        Section {
            Toggle("세션이 응답을 기다릴 때 알림", isOn: $notifyOnAttention)
            Toggle("세션 완료 시 알림", isOn: $notifyOnCompletion)
        } header: {
            Text("알림")
        } footer: {
            Text("권한 판단은 Claude Code·Codex 자체 설정(자동 모드 등)을 그대로 따라요.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Sessions

    private var sessionsSection: some View {
        Section {
            VStack(alignment: .leading) {
                Slider(value: $idleCutoffMinutes, in: 5...120, step: 5) {
                    Text("비활성 기준")
                }
                Text("\(Int(idleCutoffMinutes))분간 비활성인 세션은 오래됨으로 표시되고, \(Int(idleCutoffMinutes) * 2)분이 지나면 자동으로 사라져요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("세션")
        }
    }

    // MARK: Usage accounts

    private var accountsSection: some View {
        Section {
            ForEach(usage.enabledProviders, id: \.self) { provider in
                LabeledContent(provider.displayName) {
                    accountLabel(provider == .claude ? usage.claudeAccountLabel : usage.codexAccountLabel,
                                 missing: "확인된 로그인 없음")
                }
            }
            Button("계정 다시 확인") {
                usage.refresh(force: true)
            }
        } header: {
            Text("사용량 계정")
        } footer: {
            Text("설치된 Claude Code와 Codex에 남은 한도를 물어봐요. 로그인 정보는 읽지 않아요.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func accountLabel(_ label: String?, missing: String) -> some View {
        if let label {
            Label(label, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.system(size: 12))
        } else {
            Text(missing)
                .foregroundStyle(.secondary)
                .font(.system(size: 12))
        }
    }

    // MARK: Advanced

    private var advancedSection: some View {
        Section("설정 폴더") {
            HStack(spacing: 10) {
                Button("~/.claude 열기") {
                    NSWorkspace.shared.open(
                        AgentHookInstaller.claudeSettingsURL.deletingLastPathComponent())
                }
                Button("~/.codex 열기") {
                    NSWorkspace.shared.open(
                        AgentHookInstaller.codexHooksURL.deletingLastPathComponent())
                }
                Button("Dallang 데이터 열기") {
                    NSWorkspace.shared.open(
                        AgentHookInstaller.scriptURL.deletingLastPathComponent())
                }
            }
            .contextMenu {
                Button("사용량 갱신 진단 보기") {
                    let alert = NSAlert()
                    alert.messageText = "최근 사용량 갱신"
                    let counts = "최근 1시간 조회 시도  Claude \(usage.hourlyAttempts(.claude))회 · Codex \(usage.hourlyAttempts(.codex))회\n\n"
                    alert.informativeText = counts + (usage.diagnostics.isEmpty ? "기록이 없어요." : usage.diagnostics.suffix(5).joined(separator: "\n\n"))
                    alert.runModal()
                }
            }
        }
    }
}
