import AppKit
import SwiftUI

/// Settings → AI: connecting Claude Code and Codex, and their usage.
struct AISettingsView: View {
    @EnvironmentObject private var vm: NotchViewModel
    @ObservedObject private var installer = AgentHookInstaller.shared
    @ObservedObject private var usage = AgentUsageManager.shared
    @ObservedObject private var store = AgentSessionStore.shared

    @State private var open: Set<AgentProvider> = []
    @State private var asking: Question?
    @State private var showsRepair = false
    @State private var restoring: AgentHookInstaller.Backup?

    /// Changes another app's settings file, so it is asked first.
    private struct Question: Equatable {
        let provider: AgentProvider
        let connect: Bool
    }

    var body: some View {
        Form {
            Section {
                ForEach(AgentProvider.allCases, id: \.self) { row($0) }
            } header: {
                Text("AI 연결")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    SettingsNote("연결하면 작업 중인지, 답을 기다리는지 노치에서 볼 수 있어요. 사용량은 연결하지 않아도 보여요.")
                    ForEach(problems, id: \.self) { problem in
                        Text(problem)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Section {
                FoldRow("문제 해결", isOpen: $showsRepair) { repair }
            }
        }
        .formStyle(.grouped)
        .onAppear { installer.refreshStatus() }
    }

    private var problems: [String] {
        var lines: [String] = []
        for provider in AgentProvider.allCases {
            let name = provider.displayName
            if installer.state(provider) == .unmanaged {
                lines.append("\(name) 설정 파일이 링크이거나 읽을 수 없는 형식이라 바꾸지 않았어요. 연결을 끊으려면 원본 파일의 hooks에서 .dallang/dallang-hook.sh 항목만 지우세요.")
            }
            if store.transcriptWarnings.contains(provider) {
                let key = provider == .claude ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME"
                lines.append("\(name) 기록을 열 수 없어요. \(key)와 폴더 권한을 확인하고, 위치를 바꿨다면 Dallang을 다시 시작하세요.")
            }
        }
        if let error = installer.lastError { lines.append(error) }
        if !store.socketActive {
            lines.append("AI 작업 상태를 받지 못하고 있어요. 다른 Dallang이 실행 중인지 확인하세요.")
        }
        return lines
    }

    // MARK: One provider

    private func row(_ provider: AgentProvider) -> some View {
        let state = installer.state(provider)
        return FoldRow(isOpen: isOpen(provider)) {
            HStack(spacing: 8) {
                ProviderBadge(provider: provider).accessibilityHidden(true)
                Text(provider.displayName)
                Spacer(minLength: 8)
                status(state)
            }
        } accessory: {
            if let action = mainAction(state) {
                Button(action) { ask(provider, connect: true) }
                    .buttonStyle(SettingsButtonStyle(prominent: true))
            }
        } content: {
            if let asking, asking.provider == provider {
                InlineConfirm(text: explanation(asking), action: asking.connect ? (mainAction(state) ?? "다시 연결") : "연결 끊기") {
                    withAnimation(SettingsMotion.bounce) { self.asking = nil }
                } onConfirm: {
                    asking.connect ? installer.install(provider) : installer.uninstall(provider)
                    withAnimation(SettingsMotion.bounce) { self.asking = nil }
                }
            } else {
                Toggle("사용량 표시", isOn: Binding(
                    get: { usage.isEnabled(provider) },
                    set: { usage.setEnabled($0, for: provider) }))
                        .notchHelp("이 앱의 남은 사용량을 보여줘요. 끄면 사용량 조회와 한도 알림도 멈춰요.")
                if usage.isEnabled(provider),
                   case .error(let message, let recovery) = provider == .claude ? usage.claudeStatus : usage.codexStatus {
                    WarningRow(text: "\(message). \(recovery)", button: "다시 확인", leavesNotch: false) { usage.retry(provider) }
                }
                if state != .notInstalled, state != .unmanaged {
                    HStack(spacing: 6) {
                        if state == .installed {
                            Button("다시 연결") { ask(provider, connect: true) }
                        }
                        Button("연결 끊기") { ask(provider, connect: false) }
                    }
                }
            }
        }
    }

    private func isOpen(_ provider: AgentProvider) -> Binding<Bool> {
        Binding(
            get: { open.contains(provider) },
            set: { opens in
                if opens {
                    open.insert(provider)
                } else {
                    open.remove(provider)
                    if asking?.provider == provider { asking = nil }
                }
            }
        )
    }

    private func ask(_ provider: AgentProvider, connect: Bool) {
        withAnimation(SettingsMotion.bounce) {
            asking = Question(provider: provider, connect: connect)
            open.insert(provider)
        }
    }

    /// What the row's own button does; nil when there is nothing left to do.
    private func mainAction(_ state: AgentHookInstallState) -> String? {
        switch state {
        case .notInstalled: return "연결"
        case .updateAvailable: return "업데이트"
        case .partial: return "다시 연결"
        case .installed, .unmanaged: return nil
        }
    }

    @ViewBuilder
    private func status(_ state: AgentHookInstallState) -> some View {
        switch state {
        case .installed: Text("연결됨").foregroundStyle(.green)
        case .notInstalled: Text("연결 안 됨").foregroundStyle(.secondary)
        case .updateAvailable: Text("업데이트 필요").foregroundStyle(.orange)
        case .partial, .unmanaged: Text("확인 필요").foregroundStyle(.orange)
        }
    }

    private func explanation(_ question: Question) -> String {
        let name = question.provider.displayName
        let file = (question.provider == .claude ? AgentHookInstaller.claudeSettingsURL : AgentHookInstaller.codexHooksURL).lastPathComponent
        return question.connect
            ? "\(name) 설정 파일(\(file))에 Dallang 연결을 넣어요. 지금 파일은 ~/.dallang/backups에 먼저 보관해요. 이미 열려 있던 \(name)는 다시 시작해 주세요."
            : "\(name) 설정 파일(\(file))에서 Dallang 연결만 빼요. 지금 파일은 먼저 보관해요."
    }

    // MARK: When something is wrong

    @ViewBuilder
    private var repair: some View {
        if let restoring {
            InlineConfirm(text: "\(restoring.provider.displayName) 설정 전체를 \(label(restoring)) 상태로 되돌려요. 그 뒤에 다른 앱이 바꾼 내용도 함께 되돌아가요. 지금 파일은 먼저 보관해요.",
                          action: "되돌리기") {
                withAnimation(SettingsMotion.bounce) { self.restoring = nil }
            } onConfirm: {
                installer.restore(restoring)
                withAnimation(SettingsMotion.bounce) { self.restoring = nil }
            }
        } else {
            if installer.backups.isEmpty {
                SettingsNote("보관한 설정 파일이 없어요.")
            }
            ForEach(installer.backups) { backup in
                HStack {
                    Text("\(backup.provider.displayName) · \(label(backup))").foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("되돌리기…") { withAnimation(SettingsMotion.bounce) { restoring = backup } }
                        .disabled(installer.state(backup.provider) == .unmanaged)
                }
            }
        }
        HStack(spacing: 6) {
            folder("Claude 폴더", AgentHookInstaller.claudeSettingsURL.deletingLastPathComponent())
            folder("Codex 폴더", AgentHookInstaller.codexHooksURL.deletingLastPathComponent())
            folder("Dallang 폴더", AgentHookInstaller.scriptURL.deletingLastPathComponent())
            Button("사용량 조회 기록", action: showUsageLog)
        }
    }

    private func label(_ backup: AgentHookInstaller.Backup) -> String {
        backup.date.formatted(date: .abbreviated, time: .shortened)
    }

    private func folder(_ name: String, _ url: URL) -> some View {
        Button(name) {
            vm.close()
            NSWorkspace.shared.open(url)
        }
    }

    private func showUsageLog() {
        vm.close()
        let alert = NSAlert()
        alert.messageText = "최근 사용량 조회"
        let counts = "최근 1시간 동안  Claude \(usage.hourlyAttempts(.claude))회 · Codex \(usage.hourlyAttempts(.codex))회\n\n"
        alert.informativeText = counts + (usage.diagnostics.isEmpty ? "기록이 없어요." : usage.diagnostics.suffix(5).joined(separator: "\n\n"))
        alert.runModal()
    }
}
