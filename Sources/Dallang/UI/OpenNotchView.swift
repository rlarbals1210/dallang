import AppKit
import Combine
import SwiftUI

extension Notification.Name {
    static let dallangOpenSettings = Notification.Name("Dallang.openSettings")
}

/// The expanded notch: one screen, no tabs.
/// Status row (agent usage pills · keep-awake · pin · settings) over
/// media + quick controls.
struct OpenNotchView: View {
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject private var updater = AppUpdater.shared
    @Environment(\.colorScheme) private var scheme

    /// The open NotchShape has no outward flare anymore (it stuck out past
    /// the bezel), so the visible body starts at this view's edge.
    private let flareInset: CGFloat = 0


    /// One spacing grid: 12 outside, 10 between cards, 14 inside cards.
    private let outerInset: CGFloat = 12
    private let cardGap: CGFloat = 10

    /// Concentric with the notch's bottom corners.
    private var cardRadius: CGFloat {
        min(30, max(10, DS.openCornerRadius - outerInset))
    }

    /// Staggered entrance: status row, then cards, slightly after the shape.
    @State private var appeared = false

    var body: some View {
        VStack(spacing: cardGap) {
          // Status row + cards keep their own height, so opening the
          // settings drawer below never squeezes them.
          VStack(spacing: cardGap) {
            statusArea
                .environment(\.colorScheme, .dark) // always on black
                .padding(.horizontal, 4)
                .padding(.top, vm.geometry.notchSize.height + 2)
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { statusHeight = proxy.size.height }
                        .onChange(of: proxy.size.height) { _, h in statusHeight = h }
                })
                // Sits on almost-clear glass now: a soft shadow keeps the
                // numbers readable over bright wallpapers.
                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : -6)
                .animation(.spring(response: 0.38, dampingFraction: 0.86).delay(0.04), value: appeared)
            cards
                .foregroundStyle(.ink)
                .opacity(appeared ? 1 : 0)
                .scaleEffect(appeared ? 1 : 0.96, anchor: .top)
                .animation(.spring(response: 0.42, dampingFraction: 0.84).delay(0.09), value: appeared)
          }
          .frame(height: max(vm.baseOpenHeight - outerInset, 0), alignment: .top)
        }
        // Usage details: a card under the hovered (or clicked) usage gauge.
        .onReceive(AgentUsageManager.shared.$enabledProviders) { providers in
            visibleProviders = providers
            usageHoverTask?.cancel()
            if let usageDetail, !providers.contains(usageDetail) { closeUsageDetail() }
        }
        // Tracking areas behind the card still receive enter events. Only the
        // overlay should inherit the panel's hint presenter while it is open.
        .environment(\.notchHints, usageDetail == nil ? vm.hints : nil)
        .onChange(of: usageDetail) { _, _ in vm.hints.dismiss() }
        .overlayPreferenceValue(UsagePillAnchorKey.self) { anchors in
            usageDetailOverlay(anchors)
        }
        .padding(.horizontal, flareInset + outerInset)
        .padding(.bottom, outerInset)
        .environment(\.notchCardRadius, cardRadius)
        .foregroundStyle(.white)
        .onAppear {
            NotchInfoItem.migrate(.standard)
            AgentUsageManager.shared.setPanelVisible(true, panel: ObjectIdentifier(vm))
            appeared = true
        }
        .onDisappear {
            AgentUsageManager.shared.setPanelVisible(false, panel: ObjectIdentifier(vm))
            usageHoverTask?.cancel()
            appeared = false
        }
    }

    // MARK: Usage detail card

    /// Provider whose detail card is showing; `usagePinned` = opened by a
    /// click (stays until clicked again / outside), else it follows hover.
    @State private var visibleProviders = AgentUsageManager.shared.enabledProviders
    @State private var usageDetail: AgentProvider?
    @State private var usagePinned = false
    @State private var usageHoverTask: Task<Void, Never>?

    private func usagePillHover(_ provider: AgentProvider, _ inside: Bool) {
        guard !usagePinned else { return }
        usageHoverTask?.cancel()
        usageHoverTask = Task { @MainActor in
            // Short delay in, shorter out — so passing over doesn't flash it
            // and moving onto the card doesn't drop it.
            try? await Task.sleep(nanoseconds: inside ? 200_000_000 : 150_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                usageDetail = inside ? provider : nil
            }
        }
    }

    private func usageCardHover(_ inside: Bool) {
        guard !usagePinned else { return }
        usageHoverTask?.cancel()
        if !inside {
            usageHoverTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.18)) { usageDetail = nil }
            }
        }
    }

    private func usagePillTap(_ provider: AgentProvider) {
        usageHoverTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            if usagePinned, usageDetail == provider {
                usagePinned = false
                usageDetail = nil
            } else {
                usagePinned = true
                usageDetail = provider
            }
        }
    }

    private func closeUsageDetail() {
        usageHoverTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            usagePinned = false
            usageDetail = nil
        }
    }

    @ViewBuilder
    private func usageDetailOverlay(_ anchors: [AgentProvider: Anchor<CGRect>]) -> some View {
        GeometryReader { geo in
            if let provider = usageDetail, let anchor = anchors[provider] {
                let pill = geo[anchor]
                let width: CGFloat = 268
                ZStack(alignment: .topLeading) {
                    if usagePinned {
                        // Click anywhere else closes it, like a popover.
                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .onTapGesture { closeUsageDetail() }
                    }
                    UsageDetailCard(provider: provider, over: scheme)
                        .environment(\.colorScheme, .dark) // hangs from the black top
                        .frame(width: width)
                        .onHover { usageCardHover($0) }
                        .offset(x: min(max(pill.minX - 6, 0), max(geo.size.width - width, 0)),
                                y: pill.maxY + 6)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    // MARK: Status row

    /// Usage gauges, with the optional info line below them. Without any
    /// gauge the info takes their place, so no empty line is left.
    private var statusArea: some View {
        VStack(alignment: .leading, spacing: 4) {
            if vm.geometry.screenFrame.width < NotchWidth.minimum(visibleProviders.count) {
                // On a very narrow display fit the controls together, including the gear.
                let available = max(0, vm.openSize.width - 2 * (outerInset + 4))
                let natural = NotchWidth.minimum(visibleProviders.count) - 2 * (outerInset + 4)
                statusRow.frame(width: natural)
                    .scaleEffect(available / natural, anchor: .leading)
                    .frame(width: available, alignment: .leading)
            } else {
                statusRow
            }
            if !visibleProviders.isEmpty { NotchInfoRow() }
            DownloadProgressRow()
        }
    }

    private var statusRow: some View {
        HStack(spacing: 6) {
            // Before the spacer gets its share, or it would take two lines too early.
            if visibleProviders.isEmpty { NotchInfoRow().layoutPriority(1) }
            // Wide gap only between the two providers; the right-hand icons
            // keep their tight spacing.
            HStack(spacing: 28) {
                ForEach(visibleProviders, id: \.self) { provider in
                    UsagePill(
                        provider: provider,
                        highlighted: usageDetail == provider,
                        onHover: { usagePillHover(provider, $0) },
                        onTap: { usagePillTap(provider) }
                    )
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                LockButton()
                Button {
                    NotificationCenter.default.post(name: .dallangOpenSettings, object: nil)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .frame(width: 30, height: 30)
                        .overlay(alignment: .topTrailing) {
                            if updater.newVersion != nil {
                                Circle()
                                    .fill(Color(nsColor: .systemBlue))
                                    .frame(width: 7, height: 7)
                                    .padding(4)
                            }
                        }
                }
                .buttonStyle(.notch)
                .notchHelp(updater.newVersion.map { "새 버전 \($0)이 있어요. 설정에서 확인해요." } ?? "설정을 열어요.")
            }
        }
    }

    // MARK: Cards

    /// Media card only while something is loaded (playing or paused);
    /// otherwise quick controls take the whole width. Kept as state so
    /// playback ticks don't re-render the whole notch.
    @State private var hasMedia = false
    /// Cover clicked: Control Center–style "Now Playing" takes the whole
    /// card area. Resets when the notch closes (this view is rebuilt).
    @State private var mediaExpanded = false
    @Namespace private var mediaNS

    /// Auto height inputs: status row (with the notch gap above it) and the
    /// control column's natural height. The last non-zero controls height is
    /// kept while the expanded Now Playing card hides the column.
    @State private var statusHeight: CGFloat = 0
    @State private var controlsHeight: CGFloat = 0

    private func updateFittedHeight() {
        guard statusHeight > 0, controlsHeight > 0 else { return }
        // A cover needs some room even when the controls are short.
        let cards = max(controlsHeight, MusicManager.shared.mediaEnabled ? 200 : 0)
        let fitted = statusHeight + cardGap + cards + outerInset + 1
        if abs((vm.fittedOpenHeight ?? 0) - fitted) > 0.5 {
            vm.fittedOpenHeight = fitted
        }
    }

    private var cards: some View {
        GeometryReader { area in
            HStack(spacing: cardGap) {
                if hasMedia && mediaExpanded {
                    ExpandedMediaCard(namespace: mediaNS) { setMediaExpanded(false) }
                        .transition(.opacity)
                } else {
                    // Shown even when nothing plays ("재생 중이 아님").
                    if MusicManager.shared.mediaEnabled {
                        CompactMediaCard(namespace: mediaNS) { setMediaExpanded(true) }
                            .frame(width: max(0, area.size.width - cardGap) * 0.43)
                            .transition(.opacity)
                    }
                    QuickControlsView(horizontal: true)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: hasMedia)
        .onPreferenceChange(ControlsNaturalHeightKey.self) { height in
            guard height > 0 else { return }
            controlsHeight = height
        }
        .onChange(of: controlsHeight) { _, _ in updateFittedHeight() }
        .onChange(of: statusHeight) { _, height in
            vm.statusHeight = height
            updateFittedHeight()
        }
        .onChange(of: hasMedia) { _, _ in updateFittedHeight() }
        .onAppear {
            hasMedia = MusicManager.shared.mediaEnabled && (MusicManager.shared.playback?.hasContent ?? false)
        }
        .onReceive(MusicManager.shared.$playback
            .map { MusicManager.shared.mediaEnabled && ($0?.hasContent ?? false) }
            .removeDuplicates()) { value in
            if value != hasMedia { hasMedia = value }
            if !value { mediaExpanded = false }
        }
    }

    private func setMediaExpanded(_ expanded: Bool) {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
            mediaExpanded = expanded
        }
    }
}

// MARK: - Usage pill

/// Compact remaining quota and reset time for each reported window.
/// Tap = refresh / retry; hover = details.
private struct UsagePill: View {
    let provider: AgentProvider
    /// Its detail card is showing.
    var highlighted = false
    var onHover: (Bool) -> Void = { _ in }
    var onTap: () -> Void = {}
    @ObservedObject private var manager = AgentUsageManager.shared
    @ObservedObject private var sessions = AgentSessionStore.shared

    init(provider: AgentProvider, highlighted: Bool = false,
         onHover: @escaping (Bool) -> Void = { _ in }, onTap: @escaping () -> Void = {}) {
        self.provider = provider
        self.highlighted = highlighted
        self.onHover = onHover
        self.onTap = onTap
    }

    /// The store expires activity centrally.

    private var usage: AgentProviderUsage? {
        provider == .claude ? manager.claudeUsage : manager.codexUsage
    }
    private var status: AgentUsageStatus {
        provider == .claude ? manager.claudeStatus : manager.codexStatus
    }
    private var busy: Bool {
        manager.inFlight.contains(provider)
    }

    private var session: AgentUsageWindow? {
        usage?.windows.first { $0.id == "five_hour" || $0.id == "primary_window" || $0.label == "5시간" }
    }
    private var weekly: AgentUsageWindow? {
        usage?.windows.first { $0.id == "seven_day" || $0.id == "secondary_window" || $0.label == "주간" }
    }
    private struct Row: Identifiable {
        let label: String
        let window: AgentUsageWindow
        var id: String { window.id }
    }

    private var shown: [Row] {
        var rows: [Row] = []
        if let session { rows.append(Row(label: "5h", window: session)) }
        if let weekly { rows.append(Row(label: "주", window: weekly)) }
        if rows.isEmpty, let first = usage?.windows.first { rows.append(Row(label: first.label, window: first)) }
        return rows
    }
    /// The window closest to its limit drives the pill color and bold row.
    private var urgentID: String? {
        shown.max { $0.window.percent < $1.window.percent }?.id
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            Button {
                onTap()
            } label: {
                HStack(spacing: 9) {
                    ProviderBadge(provider: provider)
                        .overlay(alignment: .topTrailing) {
                            if sessions.needsReview(provider) {
                                Circle().fill(.orange).frame(width: 6, height: 6).offset(x: 3, y: -3)
                                    .help(sessions.needsApproval(provider) ? "승인 필요" : "확인 필요")
                            } else if sessions.isWorking(provider) {
                                WorkingDot().offset(x: 3, y: -3)
                            }
                        }
                    trailing
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 5)
                .frame(minHeight: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(highlighted ? 0.1 : 0))
                )
                .padding(.horizontal, -5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .fixedSize()
            .onHover(perform: onHover)
            .anchorPreference(key: UsagePillAnchorKey.self, value: .bounds) { [provider: $0] }
            .animation(.easeOut(duration: 0.15), value: highlighted)
        }
    }

    /// Keeps the size of the gauges in every state, so refreshing or a failed
    /// answer never moves the row or changes the notch height. While new values
    /// load the last ones stay; the detail card shows the spinner.
    @ViewBuilder
    private var trailing: some View {
        if sessions.needsApproval(provider) {
            notice("승인 필요")
        } else if !shown.isEmpty {
            gauges.opacity(manager.isStale(provider) ? 0.55 : 1)
        } else if busy {
            gauges
        } else if let until = manager.rateLimitedUntil(provider) {
            notice("⏳ \(Self.minutes(until))분 후")
        } else if status.isError || usage != nil {
            notice("⚠ 다시 시도")
        } else {
            gauges
        }
    }

    private var gauges: some View {
        HStack(spacing: 16) {
            if shown.isEmpty {
                ForEach(["5시간", "주간"], id: \.self) { blankGauge($0) }
            } else {
                ForEach(shown) { item in
                    gauge(item, urgent: item.id == urgentID && shown.count > 1)
                }
            }
        }
    }

    /// A short message in the space the gauges would take.
    private func notice(_ text: String) -> some View {
        gauges.hidden().overlay(alignment: .leading) {
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.orange)
                .lineLimit(1)
        }
    }

    /// Batteries-widget style: label + big rounded number on one line, a
    /// thin bar of what's left underneath. When a window is used up the
    /// label becomes the time until it resets.
    private func gauge(_ item: Row, urgent: Bool) -> some View {
        let left = max(100 - item.window.percent, 0)
        let tint = Self.color(item.window.percent)
        let critical = left <= 10
        let warning = item.window.percent >= 80
        let name = item.label == "5h" ? "5시간" : (item.label == "주" ? "주간" : item.label)
        let resetCaption: String? = {
            if critical, let reset = item.window.resetsAt, reset > Date() { return Self.short(reset) }
            return nil
        }()
        let caption = resetCaption ?? name
        // Wider when the reset time replaces the label, so the % never gets
        // pushed out of view.
        let width: CGFloat = resetCaption == nil ? Self.gaugeWidth : NotchWidth.wideGauge
        return gaugeFrame(
            width: width, left: left, tint: tint,
            track: critical ? tint.opacity(0.25) : .white.opacity(0.16),
            caption: Text(caption).foregroundStyle(critical ? tint.opacity(0.9) : .white.opacity(0.55)),
            value: Text("\(Int(left.rounded()))%")
                .fontWeight(urgent || warning ? .bold : .semibold)
                .foregroundStyle(warning ? tint : .white))
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: left)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(name) \(Int(left.rounded()))% 남음")
    }

    private static let gaugeWidth: CGFloat = 104

    /// Same frame without a value yet.
    private func blankGauge(_ name: String) -> some View {
        gaugeFrame(
            width: Self.gaugeWidth, left: 0, tint: .clear, track: .white.opacity(0.12),
            caption: Text(name).foregroundStyle(.white.opacity(0.4)),
            value: Text("–").fontWeight(.semibold).foregroundStyle(.white.opacity(0.4)))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(name) 사용량 \(busy ? "불러오는 중" : "없음")")
    }

    private func gaugeFrame(width: CGFloat, left: Double, tint: Color, track: Color,
                            caption: Text, value: Text) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                caption
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 2)
                value
                    .font(.system(size: 15, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .fixedSize()
            }
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(tint)
                    .frame(width: max(left > 0 ? 4 : 0, width * left / 100))
            }
            .frame(width: width, height: 4)
        }
        .frame(width: width)
    }

    /// Healthy = quiet white; warnings use the system orange/red.
    static func color(_ percent: Double) -> Color {
        if percent >= 90 { return Color(nsColor: .systemRed) }
        if percent >= 80 { return Color(nsColor: .systemOrange) }
        return .white.opacity(0.9)
    }

    static func minutes(_ until: Date) -> Int {
        max(Int((until.timeIntervalSinceNow / 60).rounded(.up)), 1)
    }

    /// "45분", "2시간 13분", "4일 3시간"
    static func short(_ date: Date) -> String {
        let total = max(Int(date.timeIntervalSinceNow / 60), 1)
        let days = total / 1440
        let hours = (total % 1440) / 60
        let minutes = total % 60
        if days > 0 { return hours > 0 ? "\(days)일 \(hours)시간" : "\(days)일" }
        if hours > 0 { return "\(hours)시간 \(minutes)분" }
        return "\(minutes)분"
    }

    static func relative(_ date: Date) -> String {
        short(date) + " 후"
    }
}

// MARK: - Usage detail card

struct UsagePillAnchorKey: PreferenceKey {
    static var defaultValue: [AgentProvider: Anchor<CGRect>] = [:]
    static func reduce(value: inout [AgentProvider: Anchor<CGRect>],
                       nextValue: () -> [AgentProvider: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// Reset times, remaining % and refresh for one provider — shown under its gauge on hover or click.
private struct UsageDetailCard: View {
    let provider: AgentProvider
    /// Of the cards below; the card itself is always dark.
    let scheme: ColorScheme
    @ObservedObject private var manager = AgentUsageManager.shared
    @ObservedObject private var sessions = AgentSessionStore.shared

    init(provider: AgentProvider, over scheme: ColorScheme) {
        self.provider = provider
        self.scheme = scheme
    }

    private var usage: AgentProviderUsage? {
        provider == .claude ? manager.claudeUsage : manager.codexUsage
    }
    private var status: AgentUsageStatus {
        provider == .claude ? manager.claudeStatus : manager.codexStatus
    }
    private var busy: Bool {
        manager.inFlight.contains(provider)
    }

    /// 5-hour first, then weekly, then anything else reported.
    private var windows: [AgentUsageWindow] {
        let all = usage?.windows ?? []
        func rank(_ w: AgentUsageWindow) -> Int {
            if w.id == "five_hour" || w.id == "primary_window" || w.label == "5시간" { return 0 }
            if w.id == "seven_day" || w.id == "secondary_window" || w.label == "주간" { return 1 }
            return 2
        }
        return all.sorted { rank($0) < rank($1) }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            VStack(alignment: .leading, spacing: 12) {
                header
                if windows.isEmpty {
                    Text(emptyText)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                } else {
                    ForEach(windows) { window in row(window) }
                }
                statusNote
                footer
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    // Darker over light cards.
                    .fill(Color.black.opacity(scheme == .light ? 0.8 : 0.55))
            )
            .ccModule(radius: 16)
            .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(provider.displayName)
                .font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 6)
            if sessions.isWorking(provider) || sessions.needsReview(provider) {
                let busy = !sessions.needsReview(provider) && sessions.isWorking(provider)
                HStack(spacing: 4) {
                    Circle().fill(busy ? Color(nsColor: .systemGreen) : .orange).frame(width: 6, height: 6)
                    Text(busy ? "작업 중" : (sessions.needsApproval(provider) ? "승인 필요" : "확인 필요"))
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    private func name(_ window: AgentUsageWindow) -> String {
        if window.id == "five_hour" || window.id == "primary_window" { return "5시간" }
        if window.id == "seven_day" || window.id == "secondary_window" { return "주간" }
        return window.label
    }

    private func row(_ window: AgentUsageWindow) -> some View {
        let left = max(100 - window.percent, 0)
        let warning = window.percent >= 80
        let tint = UsagePill.color(window.percent)
        let isSession = name(window) == "5시간"
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(name(window))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 6)
                Text("\(Int(left.rounded()))% 남음")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(warning ? tint : .white)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16))
                    Capsule().fill(tint)
                        .frame(width: max(left > 0 ? 4 : 0, geo.size.width * left / 100))
                }
            }
            .frame(height: 4)
            if let reset = window.resetsAt, reset > Date() {
                Text(Self.resetText(reset) + (isSession ? " · \(UsagePill.relative(reset))" : ""))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    @ViewBuilder
    private var statusNote: some View {
        if let until = manager.rateLimitedUntil(provider) {
            note("요청이 많아 잠시 쉬는 중 · \(UsagePill.minutes(until))분 후 다시 확인")
        }
        switch status {
        case .error(let message, let recovery):
            note("\(message)\n\(recovery)")
        case .stale(let message):
            note("\(message) · 이전 값 표시 중")
        default:
            EmptyView()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(Color(nsColor: .systemOrange))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var footer: some View {
        HStack {
            Text(updatedText)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.45))
            Spacer()
            Button {
                manager.retry(provider)
            } label: {
                Group {
                    if busy {
                        ProgressView().controlSize(.small).scaleEffect(0.6)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                }
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(.notch)
            .disabled(busy)
            .notchHelp("남은 사용량을 다시 확인해요.")
        }
    }

    private var emptyText: String {
        busy ? "불러오는 중…" : "사용량 정보 없음"
    }

    private var updatedText: String {
        guard let fetched = usage?.fetchedAt else { return "아직 갱신 안 됨" }
        let minutes = Int(Date().timeIntervalSince(fetched) / 60)
        if minutes < 1 { return "방금 갱신" }
        if minutes < 60 { return "\(minutes)분 전 갱신" }
        return "\(minutes / 60)시간 전 갱신"
    }

    /// "오후 3:40 초기화", "내일 오전 1:20 초기화", "12월 10일(목) 오전 9:00 초기화"
    static func resetText(_ date: Date) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        if calendar.isDateInToday(date) {
            formatter.dateFormat = "a h:mm"
            return formatter.string(from: date) + " 초기화"
        }
        if calendar.isDateInTomorrow(date) {
            formatter.dateFormat = "a h:mm"
            return "내일 " + formatter.string(from: date) + " 초기화"
        }
        formatter.dateFormat = "M월 d일(E) a h:mm"
        return formatter.string(from: date) + " 초기화"
    }
}

// MARK: - Provider badge

/// The installed desktop app's own icon (Claude / Codex) with the name;
/// falls back to a symbol when the app isn't installed.
struct ProviderBadge: View {
    let provider: AgentProvider

    private static let bundleIDs: [AgentProvider: [String]] = [
        .claude: ["com.anthropic.claudefordesktop", "com.anthropic.claude"],
        .codex: ["com.openai.codex", "com.openai.chat"],
    ]
    @MainActor private static var cache: [AgentProvider: NSImage] = [:]

    @MainActor
    static func icon(for provider: AgentProvider) -> NSImage? {
        if let cached = cache[provider] { return cached }
        for id in bundleIDs[provider] ?? [] {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                let image = NSWorkspace.shared.icon(forFile: url.path)
                cache[provider] = image
                return image
            }
        }
        return nil
    }

    var body: some View {
        Group {
            if let image = Self.icon(for: provider) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: provider == .claude ? "asterisk" : "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Circle().fill(Color.white.opacity(0.15)))
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityLabel(provider == .claude ? "Claude" : "Codex")
    }
}

// MARK: - Working indicator

/// Small green dot that breathes while an agent session is working.
private struct WorkingDot: View {
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(Color(nsColor: .systemGreen))
            .frame(width: 7, height: 7)
            .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1.2))
            .background(
                Circle()
                    .fill(Color(nsColor: .systemGreen).opacity(0.5))
                    .scaleEffect(pulse ? 2.2 : 1)
                    .opacity(pulse ? 0 : 0.8)
            )
            .onAppear {
                withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { pulse = true }
            }
            .accessibilityLabel("작업 중")
    }
}
