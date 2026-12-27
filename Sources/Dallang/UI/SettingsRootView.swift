import SwiftUI

/// Settings, grouped by what you see in the notch. Shown in a drawer under
/// the open notch's cards (gear button), so changes are visible live above.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, openNotch, closedNotch, mediaSound, awake, agents

    var id: String { rawValue }

    var koName: String {
        switch self {
        case .general: return "일반"
        case .appearance: return "모양"
        case .openNotch: return "열린 노치"
        case .closedNotch: return "닫힌 노치"
        case .mediaSound: return "미디어·소리"
        case .awake: return "잠자기 방지"
        case .agents: return "에이전트"
        }
    }

    /// System Settings–style colored badge behind the icon.
    var badgeColor: Color {
        switch self {
        case .general: return Color(nsColor: .systemGray)
        case .appearance: return Color(nsColor: .systemBlue)
        case .openNotch: return Color(nsColor: .systemGreen)
        case .closedNotch: return Color(nsColor: .systemOrange)
        case .mediaSound: return Color(nsColor: .systemPink)
        case .awake: return Color(nsColor: .systemBrown)
        case .agents: return Color(nsColor: .systemPurple)
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape.fill"
        case .appearance: return "paintbrush.fill"
        case .openNotch: return "rectangle.fill"
        case .closedNotch: return "capsule.fill"
        case .mediaSound: return "speaker.wave.2.fill"
        case .awake: return "cup.and.saucer.fill"
        case .agents: return "sparkles"
        }
    }
}

/// The drawer: tabs on top, the pane's form below (scrolls inside). Swipe
/// left / right on the trackpad to move between tabs.
struct SettingsDrawer: View {
    @Environment(\.notchCardRadius) private var cardRadius
    @EnvironmentObject private var settings: SettingsStore
    @AppStorage("settings.lastPane") private var paneRaw = SettingsPane.general.rawValue
    /// Which side the new pane slides in from.
    @State private var forward = true
    /// The pane leaning with the fingers; springs back to zero.
    @State private var pull = CGSize.zero
    @Namespace private var selection

    init() {}

    private var pane: SettingsPane { SettingsPane(rawValue: paneRaw) ?? .general }

    var body: some View {
        VStack(spacing: 0) {
            // Names on every tab when they fit, else on the selected one only.
            ViewThatFits(in: .horizontal) {
                tabs(named: true)
                tabs(named: false)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.horizontal, 12)

            // Same type scale as the rest of the notch: 12 pt rows,
            // 10.5 pt grey explanations, small controls.
            ZStack {
                SettingsPaneContent(pane: pane)
                    .scrollContentBackground(.hidden)
                    .scrollBounceBehavior(.always, axes: .vertical)
                    .font(.system(size: 12))
                    .controlSize(.small)
                    .toggleStyle(NotchSwitchStyle())
                    .buttonStyle(SettingsButtonStyle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(pane)
                    .transition(.asymmetric(
                        insertion: .offset(x: slideIn).combined(with: .opacity),
                        removal: .opacity))
            }
            .offset(pull)
            .clipped() // the pane must not lean over the tabs
        }
        .clipped()
        .horizontalSwipe(swipe, onPull: lean)
        .ccModule(radius: cardRadius)
        .animation(SettingsMotion.bounce, value: paneRaw)
    }

    private var slideIn: CGFloat {
        (SettingsMotion.reduced ? 24 : 90) * (forward ? 1 : -1)
    }

    private func lean(_ target: CGSize) {
        guard target != pull else { return }
        if target == .zero {
            withAnimation(SettingsMotion.bounce) { pull = .zero }
        } else if !SettingsMotion.reduced {
            // Sideways sticks to the fingers; scrolling is smoothed.
            withAnimation(target.width != 0 ? nil : .interactiveSpring(response: 0.2, dampingFraction: 0.9)) { pull = target }
        }
    }

    private func select(_ item: SettingsPane) {
        let all = SettingsPane.allCases
        guard item != pane, let old = all.firstIndex(of: pane), let new = all.firstIndex(of: item) else { return }
        forward = new > old
        paneRaw = item.rawValue
    }

    /// One tab per swipe; stops at both ends.
    private func swipe(_ step: Int) {
        let all = SettingsPane.allCases
        guard let index = all.firstIndex(of: pane), all.indices.contains(index + step) else { return }
        select(all[index + step])
        if settings.hapticFeedback {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    private func tabs(named: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(SettingsPane.allCases) { item in tab(item, named: named || item == pane, rowNamed: named) }
        }
    }

    private func tab(_ item: SettingsPane, named: Bool, rowNamed: Bool) -> some View {
        let selected = item == pane
        return Button { select(item) } label: {
            HStack(spacing: 5) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(item.badgeColor.gradient))
                    .scaleEffect(selected ? 1.1 : 1)
                if named {
                    Text(item.koName)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(selected ? 1 : 0.7))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background {
                if selected {
                    // Slides from tab to tab. ViewThatFits also measures the
                    // other row, so each row has its own.
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                        .matchedGeometryEffect(id: rowNamed, in: selection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsTabStyle())
        .help(item.koName)
        .accessibilityLabel(item.koName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SettingsPaneContent: View {
    let pane: SettingsPane

    var body: some View {
        switch pane {
        case .general: GeneralSettingsView()
        case .appearance: AppearanceSettingsView()
        case .openNotch: OpenNotchSettingsView()
        case .closedNotch: ClosedNotchSettingsView()
        case .mediaSound:
            Form {
                MediaSettingsView()
                HUDSettingsView()
            }
            .formStyle(.grouped)
        case .awake: AwakeSettingsView()
        case .agents: AgentsSettingsView()
        }
    }
}

// MARK: - Shared rows

/// Toggle with a one-line grey explanation under the title.
struct DetailToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    init(_ title: String, detail: String, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// "기본값으로 되돌리기" at the bottom of a pane, with a confirmation.
struct ResetDefaultsSection: View {
    let action: () -> Void
    @State private var confirming = false

    var body: some View {
        Section {
            HStack {
                Spacer()
                Button("기본값으로 되돌리기") { confirming = true }
                    .confirmationDialog("이 화면의 설정을 기본값으로 되돌릴까요?", isPresented: $confirming) {
                        Button("되돌리기", role: .destructive, action: action)
                        Button("취소", role: .cancel) {}
                    }
            }
        }
    }
}

// MARK: - 일반

struct GeneralSettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @State private var launchAtLogin = false

    var body: some View {
        Form {
            Section("열기") {
                DetailToggle("마우스 올리면 열기",
                             detail: "노치에 마우스를 올리면 바로 열려요. 끄면 클릭해야 열려요.",
                             isOn: $settings.openOnHover)
                if settings.openOnHover {
                    LabeledContent("열리기까지 기다리는 시간") {
                        HStack {
                            Slider(value: $settings.hoverDelay, in: 0...1)
                                .frame(width: 160)
                            Text(String(format: "%.1f초", settings.hoverDelay))
                                .monospacedDigit()
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                }
                DetailToggle("햅틱 피드백",
                             detail: "노치를 열거나 꾹 눌러 고정할 때 트랙패드가 살짝 진동해요.",
                             isOn: $settings.hapticFeedback)
            }
            Section {
                Picker("전체화면일 때 숨기기", selection: $settings.fullscreenHideMode) {
                    Text("영상 볼 때만").tag("video")
                    Text("항상").tag("always")
                    Text("숨기지 않음").tag("never")
                }
                DetailToggle("모든 디스플레이에 표시",
                             detail: "연결된 모든 모니터 위쪽에 노치를 띄워요.",
                             isOn: $settings.showOnAllDisplays)
                DetailToggle("노치 없는 모니터에도 표시",
                             detail: "외장 모니터처럼 노치가 없는 화면에는 가상 노치를 그려요.",
                             isOn: $settings.fakeNotchOnExternalDisplays)
                    .disabled(!settings.showOnAllDisplays)
            } header: {
                Text("화면")
            }
            Section("시스템") {
                Toggle("로그인 시 실행", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        settings.launchAtLogin = newValue
                    }
                DetailToggle("메뉴 막대에 아이콘 표시",
                             detail: "꺼도 노치의 톱니바퀴나 우클릭 메뉴로 설정을 열 수 있어요.",
                             isOn: $settings.showMenuBarIcon)
                LabeledContent("권한") {
                    Button("한눈에 보기…") { PermissionSetupWindow.shared.show() }
                }
                LabeledContent("노치 숨기기/보이기", value: "⌥⌘N")
                LabeledContent("노치 조작") {
                    Text("더블클릭: 잠자기 방지 · 스크롤: 잠자기 방지 시간 · 꾹 누르기: 고정")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent("버전",
                               value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")
                Button(role: .destructive) {
                    NSApp.terminate(nil)
                } label: {
                    Label("Dallang 종료", systemImage: "power")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = settings.launchAtLogin }
    }
}

// MARK: - 모양

struct AppearanceSettingsView: View {
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                Label("바꾸는 대로 위 노치에 바로 보여요.", systemImage: "eye")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Section("배경") {
                Picker("스타일", selection: $settings.backgroundStyle) {
                    Text("유리 (제어센터 스타일)").tag(DS.widgetStyleTag)
                    Text("검정").tag("black")
                    Text("그라데이션").tag("gradient")
                    Text("앨범아트 색상").tag("artwork")
                }
                if settings.backgroundStyle == "gradient" {
                    ColorPicker("그라데이션 위", selection: colorBinding($settings.gradientStartHex), supportsOpacity: false)
                    ColorPicker("그라데이션 아래", selection: colorBinding($settings.gradientEndHex), supportsOpacity: false)
                }
                ColorPicker("강조 색상", selection: colorBinding($settings.accentHex), supportsOpacity: false)
                DetailToggle("테두리 빛",
                             detail: "열린 노치 가장자리에 유리 같은 얇은 빛 테두리를 그려요.",
                             isOn: $settings.showBorderGlow)
            }
            Section("크기") {
                LabeledContent("너비") {
                    HStack {
                        Slider(value: $settings.openWidth, in: 520...1200, step: 20)
                            .frame(width: 180)
                        Text("\(Int(settings.openWidth)) pt").monospacedDigit()
                            .frame(width: 52, alignment: .trailing)
                    }
                }
                DetailToggle("높이 자동 조절",
                             detail: "내용이 스크롤 없이 다 보이도록 높이를 맞춰요.",
                             isOn: $settings.autoOpenHeight)
                if !settings.autoOpenHeight {
                    LabeledContent("높이") {
                        HStack {
                            Slider(value: $settings.openHeight, in: 180...460, step: 10)
                                .frame(width: 180)
                            Text("\(Int(settings.openHeight)) pt").monospacedDigit()
                                .frame(width: 52, alignment: .trailing)
                        }
                    }
                }
                LabeledContent("모서리 둥글기") {
                    HStack {
                        Slider(value: $settings.openCornerRadius, in: 10...40)
                            .frame(width: 180)
                        Text("\(Int(settings.openCornerRadius))").monospacedDigit()
                            .frame(width: 52, alignment: .trailing)
                    }
                }
            }
            ResetDefaultsSection {
                settings.backgroundStyle = DS.widgetStyleTag
                settings.gradientStartHex = "#101018"
                settings.gradientEndHex = "#000000"
                settings.accentHex = "#FF8A3D"
                settings.showBorderGlow = false
                settings.openWidth = 760
                settings.autoOpenHeight = true
                settings.openCornerRadius = 40
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 닫힌 노치

/// Everything that shows up beside the closed notch: live activities and
/// short alerts, in one place.
struct ClosedNotchSettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject private var bluetooth = BluetoothMonitor.shared
    @AppStorage(InputSourceMonitor.enabledKey) private var inputSourceAlert = true
    @AppStorage(UsageLimitMonitor.enabledKey) private var usageLimitAlert = true
    @AppStorage(UsageLimitMonitor.changeKey) private var usageChangeAlert = true
    @AppStorage(StorageMonitor.enabledKey) private var storageAlert = true
    @AppStorage(BluetoothBatteryService.enabledKey) private var bluetoothBatteryAlert = true
    @AppStorage("systemEvents.lowBatteryAlerts") private var lowBatteryAlerts = true
    // Off until chosen: turning it on is what asks for the Bluetooth permission.
    @AppStorage("systemEvents.bluetoothLiveActivity") private var bluetoothLiveActivity = false

    var body: some View {
        Form {
            Section {
                DetailToggle("지금 재생 중",
                             detail: "왼쪽에 앨범 커버, 오른쪽에 재생 막대가 보여요.",
                             isOn: $settings.mediaLiveActivity)
                DetailToggle("에이전트 세션",
                             detail: "Claude Code·Codex가 일하는 중이면 오른쪽에 표시해요.",
                             isOn: $settings.agentsLiveActivity)
                DetailToggle("다가오는 일정",
                             detail: "45분 안에 시작하는 일정이 있으면 오른쪽에 시간과 제목이 보여요.",
                             isOn: $settings.calendarLiveActivity)
                if settings.calendarLiveActivity { CalendarAccessRow() }
            } header: {
                Text("항상 보이는 것")
            } footer: {
                Text("잠자기 방지가 켜져 있으면 오른쪽 끝에 커피잔이 보여요.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("잠깐 뜨는 알림") {
                DetailToggle("충전·배터리",
                             detail: "충전기를 꽂거나 뺄 때, 완충됐을 때, 저전력 모드가 바뀔 때.",
                             isOn: $settings.batteryLiveActivity)
                DetailToggle("배터리 부족",
                             detail: "배터리가 20%, 10% 아래로 내려갈 때.",
                             isOn: $lowBatteryAlerts)
                DetailToggle("블루투스 연결",
                             detail: "기기가 연결되거나 끊길 때. 켜면 블루투스 권한이 필요해요.",
                             isOn: $bluetoothLiveActivity)
                if bluetoothLiveActivity, bluetooth.permissionDenied {
                    HStack {
                        Label("블루투스 접근이 꺼져 있어요", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("설정 열기") { BluetoothMonitor.openBluetoothPrivacySettings() }
                            .controlSize(.small)
                    }
                }
                DetailToggle("이어폰 배터리",
                             detail: "에어팟 등을 연결하면 양쪽 배터리를 함께 보여줘요.",
                             isOn: $bluetoothBatteryAlert)
                DetailToggle("한/영 전환",
                             detail: "입력 언어를 바꾸면 '한'이나 'A'가 잠깐 떠요.",
                             isOn: $inputSourceAlert)
                DetailToggle("사용량 변화",
                             detail: "Claude·Codex 5시간 사용량이 바뀔 때 남은 %를 보여줘요.",
                             isOn: $usageChangeAlert)
                DetailToggle("사용량 한도 임박",
                             detail: "5시간 사용량이 20%·5% 남았을 때와 다시 쓸 수 있게 됐을 때.",
                             isOn: $usageLimitAlert)
                DetailToggle("저장 공간 부족",
                             detail: "남은 공간이 20GB, 10GB 아래로 내려갈 때.",
                             isOn: $storageAlert)
                TerminalNotifySettingsRow()
            }

            ResetDefaultsSection {
                settings.mediaLiveActivity = true
                settings.agentsLiveActivity = false
                settings.calendarLiveActivity = true
                settings.batteryLiveActivity = true
                lowBatteryAlerts = true
                bluetoothLiveActivity = false
                bluetoothBatteryAlert = true
                inputSourceAlert = true
                usageChangeAlert = true
                usageLimitAlert = true
                storageAlert = true
            }
        }
        .formStyle(.grouped)
        .onAppear {
            bluetooth.retryAfterPermissionChange()
            CalendarManager.shared.refresh()
        }
    }
}
