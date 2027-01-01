import SwiftUI
import Combine

/// The collapsed notch sliver: live-activity wings either side of the physical
/// notch cutout. Wing content is measured via preference keys and fed back to
/// the view model so the black shape grows to fit.
struct ClosedNotchView: View {
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var settings: SettingsStore

    @ObservedObject private var peek = SneakPeekCoordinator.shared
    @ObservedObject private var alerts = NotchAlertCoordinator.shared
    @ObservedObject private var music = MusicManager.shared
    @ObservedObject private var agents = AgentSessionStore.shared
    @ObservedObject private var calendar = CalendarManager.shared
    @ObservedObject private var awake = AwakeManager.shared
    @ObservedObject private var awakeFeedback = AwakeToggleFeedback.shared
    @ObservedObject private var downloads = DownloadMonitor.shared
    @ObservedObject private var microphone = MicrophoneMute.shared

    /// The playing song's cover takes the left side.
    private var showsCover: Bool {
        settings.mediaLiveActivity && music.mediaEnabled && music.playback?.hasContent == true
    }

    var body: some View {
        HStack(spacing: 0) {
            leftWing
                .frame(height: vm.geometry.notchSize.height)
                .fixedSize()
                .background(WingWidthReader(side: .left))
            Color.clear
                .frame(width: vm.geometry.notchSize.width, height: vm.geometry.notchSize.height)
            rightWing
                .frame(height: vm.geometry.notchSize.height)
                .fixedSize()
                .background(WingWidthReader(side: .right))
        }
        .onPreferenceChange(WingWidthPreferenceKey.self) { widths in
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                vm.leftWingWidth = widths[.left] ?? 0
                vm.rightWingWidth = widths[.right] ?? 0
            }
        }
        .onAppear { alerts.setClosed(ObjectIdentifier(vm), true) }
        .onDisappear { alerts.setClosed(ObjectIdentifier(vm), false) }
    }

    // MARK: Wing content

    @ViewBuilder
    private var leftWing: some View {
        if peek.visible {
            // Icon only (no number) → a compact left wing; "음소거" needs a
            // little more room.
            HUDWingLeftView(sizesItself: true)
                .padding(.leading, 8)
        } else if let alert = alerts.current {
            NotchAlertLeftWing(alert: alert)
        } else if showsCover {
            MediaClosedWingLeft()
                .padding(.leading, 7)
                .padding(.trailing, 3)
        } else if !downloads.items.isEmpty {
            DownloadClosedIcon()
        }
    }

    @ViewBuilder
    private var rightWing: some View {
        if peek.visible {
            HUDWingRightView()
                .frame(width: 96)
                .padding(.trailing, 8)
        } else if let alert = alerts.current {
            NotchAlertRightWing(alert: alert)
        } else if (settings.agentsLiveActivity || settings.agentsNotify) && (agents.needsApproval(.claude) || agents.needsApproval(.codex)) {
            Text("승인 필요").font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                .padding(.horizontal, 12)
        } else {
            // Timers and to-dos no longer have a screen in the notch, so
            // their wings (a count you could never clear) are gone too.
            HStack(spacing: 7) {
                if let item = downloads.items.first {
                    DownloadClosedWing(item: item)
                } else if settings.mediaLiveActivity {
                    MediaClosedWingRight()
                }
                if settings.agentsLiveActivity {
                    AgentsClosedWingView(onTap: { vm.open() })
                }
                if settings.calendarLiveActivity {
                    CalendarNextEventWing()
                }
                if awake.isEffectivelyAwake || awakeFeedback.showingOff {
                    AwakeClosedIndicator()
                }
                if microphone.isMuted { MicrophoneClosedIndicator() }
            }
            .padding(.leading, 3)
            .padding(.trailing, hasAnyRightContent ? 8 : 0)
        }
    }

    static func batteryAlert(_ event: BatteryEvent, battery: BatteryMonitor) -> NotchAlert {
        func levelSymbol(_ percent: Int) -> String {
            switch percent {
            case ..<13: return "battery.0percent"
            case ..<38: return "battery.25percent"
            case ..<63: return "battery.50percent"
            case ..<88: return "battery.75percent"
            default: return "battery.100percent"
            }
        }
        switch event {
        case .pluggedIn(let percent):
            return NotchAlert(style: .symbol("bolt.fill"),
                              title: battery.isCharging ? "충전 중" : "전원 연결됨",
                              detail: "\(percent)%", value: "\(percent)%", tint: battery.isCharging ? .green : .white)
        case .unplugged(let percent):
            return NotchAlert(style: .symbol(levelSymbol(percent)), title: "배터리 사용 중",
                              detail: "\(percent)%", value: "\(percent)%", tint: .white)
        case .chargedFull:
            return NotchAlert(style: .symbol("battery.100percent.bolt"), title: "완충됨",
                              detail: "100%", value: "100%", tint: .green)
        case .lowBattery(let percent):
            return NotchAlert(style: .symbol(levelSymbol(percent)), title: "배터리 부족",
                              detail: "\(percent)%", value: "\(percent)%", tint: .red)
        case .lowPowerModeChanged(let enabled):
            return NotchAlert(style: .symbol("leaf.fill"), title: enabled ? "저전력 모드 켬" : "저전력 모드 끔",
                              detail: "\(battery.percentage)%", value: enabled ? "켬" : "끔", tint: enabled ? .yellow : .white)
        }
    }

    private var hasAnyRightContent: Bool {
        (settings.mediaLiveActivity && music.playback != nil)
            || (settings.agentsLiveActivity && agents.liveSessionCount > 0)
            || (settings.calendarLiveActivity && CalendarNextEventWing.isShowing(calendar.nextEvent))
            || awake.isEffectivelyAwake || awakeFeedback.showingOff
            || !downloads.items.isEmpty || microphone.isMuted
    }


}

// MARK: - Wing width measurement

enum WingSide: Hashable {
    case left, right
}

struct WingWidthPreferenceKey: PreferenceKey {
    static var defaultValue: [WingSide: CGFloat] = [:]
    static func reduce(value: inout [WingSide: CGFloat], nextValue: () -> [WingSide: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: max)
    }
}

private struct WingWidthReader: View {
    let side: WingSide

    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(key: WingWidthPreferenceKey.self, value: [side: proxy.size.width])
        }
    }
}

// MARK: - Keep-awake indicator

/// Small cup at the right end of the closed notch while keep-awake is on:
/// white when turned on by hand, green when on automatically
/// (agents / downloads). Double-click the notch to toggle: green turns white,
/// turning on bounces the cup, turning off leaves an empty cup for a moment. Scrolling
/// shows the time beside it (the open notch keeps showing a running timer).
struct AwakeClosedIndicator: View {
    private let open: Bool
    @ObservedObject private var awake = AwakeManager.shared
    @ObservedObject private var feedback = AwakeToggleFeedback.shared

    init(open: Bool = false) {
        self.open = open
    }

    var body: some View {
        HStack(spacing: 4) {
            cup
            if !open, awake.isActive, feedback.adjusting {
                time.transition(.opacity)
            }
        }
        // Beside the cup without moving it.
        .overlay(alignment: .leading) {
            if open, awake.isActive, awake.endsAt != nil || feedback.adjusting {
                TimelineView(.periodic(from: .now, by: 20)) { _ in time }
                    .offset(x: 22)
                    .transition(.opacity)
            }
        }
        .help(help)
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    private var time: some View {
        let label = AwakeTime.label(awake.minutesLeft())
        return Text(label)
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.85))
            .contentTransition(.numericText())
            .animation(.easeOut(duration: 0.15), value: label)
            .lineLimit(1)
            .fixedSize()
    }

    private var cup: some View {
        let on = awake.isEffectivelyAwake
        return Image(systemName: on ? "cup.and.saucer.fill" : "cup.and.saucer")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(on
                ? (awake.isActive ? Color.white : Color(red: 0.36, green: 0.87, blue: 0.52))
                : Color.white.opacity(0.5))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: feedback.pulse)
            .frame(width: 18, height: 18)
    }

    private var help: String {
        if awake.isActive {
            return "잠자기 방지 켜짐 · 스크롤로 시간 조절 · 더블클릭해서 끄기"
        }
        if !awake.isEffectivelyAwake { return "잠자기 방지 꺼짐" }
        let reasons = awake.autoReasons.joined(separator: ", ")
        return "잠자기 방지 자동으로 켜짐" + (reasons.isEmpty ? "" : " (\(reasons))") + " · 더블클릭하면 직접 켜기로 바뀌어요"
    }
}

/// Feedback for the double-click toggle (no text alert).
@MainActor
final class AwakeToggleFeedback: ObservableObject {
    static let shared = AwakeToggleFeedback()
    /// Set for ~1.2 s after a toggle: true = just turned on, false = off.
    /// Closed notch: an empty cup lingers after "off". Open notch: the cup
    /// flashes beside the camera cutout either way.
    @Published private(set) var flash: Bool?
    /// Bumped on turn-on to bounce the cup.
    @Published private(set) var pulse = 0
    private var hideTask: Task<Void, Never>?
    /// True while the time is being scrolled, and a moment after.
    @Published private(set) var adjusting = false
    private var adjustTask: Task<Void, Never>?

    var showingOff: Bool { flash == false }

    private init() {}

    func adjusted() {
        adjustTask?.cancel()
        if !adjusting {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { adjusting = true }
        }
        adjustTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard let self, !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { self.adjusting = false }
        }
    }

    func toggled(on: Bool) {
        hideTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { flash = on }
        if on { pulse += 1 }
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { self.flash = nil }
        }
    }
}
