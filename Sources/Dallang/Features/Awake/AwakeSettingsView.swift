import SwiftUI

/// Settings → 잠자기 방지. On/off also works by double-clicking the notch;
/// the closed notch shows a cup while it's on.
struct AwakeSettingsView: View {
    @EnvironmentObject private var vm: NotchViewModel
    @ObservedObject private var awake = AwakeManager.shared

    private var manualBinding: Binding<Bool> {
        Binding(
            get: { awake.isActive },
            set: { $0 ? awake.start(duration: nil) : awake.stop() }
        )
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { timeline in
            Form {
                Section {
                    Toggle("잠자기 방지", isOn: manualBinding)
                        .notchHelp("맥이 가만히 있어도 잠들지 않게 해요.")
                    AwakeTimeEditor(now: timeline.date)
                } header: {
                    Text("켜기")
                } footer: {
                    Text(statusText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Section("켜져 있는 동안") {
                    Toggle("디스플레이도 켜 두기", isOn: $awake.keepDisplayOn)
                        .notchHelp("잠자기를 막는 동안 화면도 꺼지지 않게 해요.")
                    DetailToggle("덮개를 닫아도 켜 두기",
                                 detail: "뜨거워질 수 있으니 가방에 넣기 전에는 꺼 주세요.",
                                 isOn: $awake.keepAwakeWhenLidClosed)
                                     .notchHelp("덮개를 닫아도 맥이 잠들지 않게 해요.")
                    if awake.keepAwakeWhenLidClosed, !awake.lidSetupDone {
                        WarningRow(text: "처음 한 번 관리자 암호가 필요해요", button: "권한 설치…") { awake.setUpLidClosedMode() }
                    }
                    if awake.lidSetupDone {
                        HStack {
                            SettingsNote("관리자 권한이 설치돼 있어요. Dallang을 지우기 전에 제거하세요.")
                            Spacer(minLength: 8)
                            Button("권한 제거…") {
                                vm.close()
                                awake.removeLidClosedMode()
                            }
                        }
                    }
                }

                Section {
                    DetailToggle("AI 작업 중", detail: "Claude 앱의 작업은 손쉬운 사용 권한이 있어야 알 수 있어요.",
                                 isOn: $awake.autoForAgents)
                                     .notchHelp("AI가 작업하는 동안 자동으로 잠자기를 막아요.")
                    DetailToggle("다운로드 중", detail: "다운로드 폴더에 받는 중인 파일이 있는지만 봐요.",
                                 isOn: $awake.autoForDownloads)
                                     .notchHelp("다운로드 폴더에 받는 중인 파일이 있으면 잠자기를 막아요.")
                } header: {
                    Text("자동으로 켜기")
                } footer: {
                    SettingsNote("배터리가 20% 아래로 내려가면 자동으로 꺼져요.")
                }
            }
            .formStyle(.grouped)
        }
    }

    private var statusText: String {
        var lines: [String] = []
        if awake.stoppedForLowBattery {
            lines.append("배터리 20% 미만이라 잠자기 방지를 해제했어요.")
        }
        if awake.isActive {
            if let ends = awake.endsAt {
                lines.append("켜짐 · \(AwakeTime.label(awake.minutesLeft())) 남음 (\(ends.formatted(date: .omitted, time: .shortened))에 꺼져요)")
            } else {
                lines.append("켜짐 · 끌 때까지")
            }
        }
        if awake.autoPaused {
            lines.append("직접 꺼서 자동 켜기를 잠시 멈췄어요. 지금 작업이 끝나면 다시 동작해요.")
        } else if !awake.autoReasons.isEmpty {
            lines.append("지금 자동으로 켜짐: " + awake.autoReasons.joined(separator: ", "))
        }
        if awake.lidModeApplied { lines.append("덮어도 깨어 있어요.") }
        lines.append("노치를 더블클릭해도 켜고 끌 수 있어요. 커피잔이 켜져 있을 때 노치에서 스크롤하면 시간이 바뀌어요.")
        return lines.joined(separator: "\n")
    }
}

/// How long manual mode stays on: slider, − / + and a text field, all showing
/// the same remaining time. Choosing a time turns keep-awake on.
private struct AwakeTimeEditor: View {
    /// Only re-renders this row with the pane's timeline; the time left is
    /// always computed from the current time.
    let now: Date
    @ObservedObject private var awake = AwakeManager.shared
    @State private var draft = ""
    @State private var invalid = false
    /// Presses per direction; each one makes the icon hop.
    @State private var steps: [Int: Int] = [:]
    @FocusState private var editing: Bool

    init(now: Date) {
        self.now = now
    }

    private var fieldText: String {
        awake.isActive ? AwakeTime.label(awake.minutesLeft()) : ""
    }

    private var position: Binding<Double> {
        Binding(
            get: { AwakeTime.position(awake.minutesLeft()) },
            set: { awake.setTime(AwakeTime.minutes(at: $0)) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("켜 둘 시간")
                Spacer(minLength: 8)
                stepButton("minus", "시간 줄이기", -1)
                    .disabled(awake.minutesLeft() == nil)
                TextField("켜 둘 시간", text: $draft, prompt: Text("예: 1시간 30분"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .multilineTextAlignment(.center)
                    .frame(width: 110)
                    .focused($editing)
                    .onSubmit {
                        commit()
                        editing = false
                    }
                    .accessibilityLabel("켜 둘 시간 입력")
                stepButton("plus", "시간 늘리기", 1)
            }
            Slider(value: position, in: AwakeTime.sliderRange) {
                Text("켜 둘 시간")
            } minimumValueLabel: {
                Text("계속")
            } maximumValueLabel: {
                Text("12시간")
            }
            .labelsHidden()
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            if editing || invalid {
                Text(invalid ? "시간을 읽지 못했어요. 90, 1:30, 1시간 30분처럼 써 주세요."
                             : "숫자만 쓰면 분이에요. 예: 90, 1:30, 1시간 30분 (최대 24시간)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(invalid ? Color.orange : Color.secondary)
            }
        }
        .onAppear { draft = fieldText }
        .onChange(of: fieldText) { _, text in
            invalid = false
            if !editing { draft = text }
        }
        .onChange(of: editing) { _, focused in
            if focused { invalid = false } else { commit() }
        }
    }

    private func stepButton(_ icon: String, _ label: String, _ direction: Int) -> some View {
        Button {
            awake.stepTime(direction)
            steps[direction, default: 0] += 1
        } label: {
            Image(systemName: icon)
                .symbolEffect(.bounce, value: SettingsMotion.reduced ? 0 : steps[direction, default: 0])
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 18, height: 14)
        }
        .buttonStyle(.automatic) // the system one repeats while held
        .buttonRepeatBehavior(.enabled)
        .notchHelp(direction < 0 ? "잠자기를 막을 시간을 줄여요." : "잠자기를 막을 시간을 늘려요.")
        .accessibilityLabel(label)
    }

    /// Enter or leaving the field. Untouched or empty text changes nothing.
    private func commit() {
        let text = draft.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text != fieldText else {
            draft = fieldText
            return
        }
        switch AwakeTime.parse(text) {
        case .unlimited?:
            invalid = false
            if !awake.isActive || awake.endsAt != nil { awake.start(duration: nil) }
        case .minutes(let minutes)?:
            invalid = false
            awake.setTime(minutes)
        case nil:
            invalid = true
        }
        draft = fieldText
    }
}
