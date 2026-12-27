import SwiftUI
import Combine

/// Watches the Claude / Codex 5-hour windows in the background and flashes a
/// warning in the notch when usage crosses 80 % and again at 95 % (shown as
/// 20 % / 5 % left). Each level
/// fires once per reset period.
@MainActor
final class UsageLimitMonitor {
    static let shared = UsageLimitMonitor()
    static let enabledKey = "alerts.usageLimit"
    static let changeKey = "alerts.usageChange"
    static let thresholds: [Double] = [80, 95]

    private var cancellables: Set<AnyCancellable> = []
    /// provider → (reset time last reported, highest threshold already announced)
    private var announced: [AgentProvider: (reset: Date?, level: Double)] = [:]
    /// Last 5-hour percentage seen per provider (for the "changed" flash).
    private var lastPercent: [AgentProvider: Int] = [:]
    // Keep each exhausted window pending until that same window reports capacity.
    private var exhaustedWindows: [AgentProvider: Set<String>] = [:]
    private var started = false

    private init() {
        UserDefaults.standard.register(defaults: [Self.enabledKey: true, Self.changeKey: true])
    }

    func start() {
        guard !started else { return }
        started = true
        let usage = AgentUsageManager.shared
        usage.$claudeUsage
            .compactMap { $0 }
            .sink { [weak self] in self?.evaluate(.claude, $0) }
            .store(in: &cancellables)
        usage.$codexUsage
            .compactMap { $0 }
            .sink { [weak self] in self?.evaluate(.codex, $0) }
            .store(in: &cancellables)

        AgentUsageManager.shared.start()
    }

    func reset(_ provider: AgentProvider) {
        announced[provider] = nil
        lastPercent[provider] = nil
        exhaustedWindows[provider] = nil
        NotchAlertCoordinator.shared.dismissUsage(provider)
    }

    private func evaluate(_ provider: AgentProvider, _ usage: AgentProviderUsage) {
        guard AgentUsageManager.shared.isEnabled(provider) else { return }
        let windowID = provider == .claude ? "five_hour" : "primary_window"
        let weeklyID = provider == .claude ? "seven_day" : "secondary_window"
        let quotas = usage.windows.filter { $0.id == windowID || $0.id == weeklyID }
        let recovered = updateRecovery(provider, windows: quotas, primaryID: windowID)
        guard let window = quotas.first(where: { $0.id == windowID }) else { return }

        // A new reset time means a new period. The reported time jitters by
        // fractions of a second around a whole minute, so compare the distance.
        let reset = window.resetsAt
        var record = announced[provider] ?? (reset: reset, level: 0)
        if !Self.samePeriod(record.reset, reset) || window.percent < record.level - 10 {
            record.level = 0
        }
        record.reset = reset
        let reached = Self.thresholds.last { window.percent >= $0 } ?? 0
        let percent = Int(window.percent.rounded())
        let previous = lastPercent[provider]
        lastPercent[provider] = percent
        if recovered && UserDefaults.standard.bool(forKey: Self.enabledKey) {
            announced[provider] = (reset: reset, level: reached)
            let name = provider == .claude ? "Claude" : "Codex"
            NotchAlertCoordinator.shared.show(
                NotchAlert(style: .symbol("checkmark.circle.fill"), title: "\(name) 한도 회복",
                           detail: "다시 사용할 수 있어요", tint: .green, quota: provider),
                duration: 6
            )
            return
        }
        guard reached > record.level, UserDefaults.standard.bool(forKey: Self.enabledKey) else {
            announced[provider] = reached > record.level ? (reset: reset, level: reached) : record
            showChange(provider, percent: percent, previous: previous)
            return
        }
        announced[provider] = (reset: reset, level: reached)

        let name = provider == .claude ? "Claude" : "Codex"
        // Same language as the open notch: what's LEFT, not what's used.
        // "Claude 5시간 18% 남음 · 1시간 23분 후 초기화"
        let detail = window.resetsAt.map { Self.remaining(until: $0) + " 후 초기화" }
        NotchAlertCoordinator.shared.show(
            NotchAlert(
                style: .symbol("exclamationmark.triangle.fill"),
                title: "\(name) 5시간 \(max(100 - Int(window.percent.rounded()), 0))% 남음",
                detail: detail,
                tint: reached >= 95 ? .red : .orange, quota: provider
            ),
            duration: 6
        )
        if UserDefaults.standard.bool(forKey: "hapticFeedback") {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }

    nonisolated static func samePeriod(_ old: Date?, _ new: Date?) -> Bool {
        guard let old, let new else { return old == nil && new == nil }
        return abs(new.timeIntervalSince(old)) < 600
    }

    private func updateRecovery(_ provider: AgentProvider, windows: [AgentUsageWindow], primaryID: String) -> Bool {
        let previous = exhaustedWindows[provider] ?? []
        var pending = previous
        for window in windows where window.percent >= 100 {
            pending.insert(window.id)
        }
        // A partial response cannot confirm recovery of a previously full quota.
        let available = Set(windows.filter { $0.percent < 100 }.map(\.id))
        if !pending.isEmpty, available.contains(primaryID), pending.isSubset(of: available) {
            exhaustedWindows[provider] = []
            return true
        }
        exhaustedWindows[provider] = pending
        return false
    }

    /// Brief neutral flash when the 5-hour percentage moves (skips the very
    /// first reading so launching the app stays quiet).
    private func showChange(_ provider: AgentProvider, percent: Int, previous: Int?) {
        guard let previous, previous != percent,
              UserDefaults.standard.bool(forKey: Self.changeKey) else { return }
        let name = provider == .claude ? "Claude" : "Codex"
        // Just what's left: "Claude 5시간 38% 남음".
        let left = max(100 - percent, 0)
        NotchAlertCoordinator.shared.show(
            NotchAlert(style: .symbol("gauge.with.dots.needle.50percent"),
                       title: "\(name) 5시간 \(left)% 남음", detail: nil, tint: .white, usageChange: provider),
            duration: 3
        )
    }

    private static func remaining(until date: Date) -> String {
        let minutes = max(Int(date.timeIntervalSinceNow / 60), 0)
        let hours = minutes / 60
        if hours > 0 { return "\(hours)시간 \(minutes % 60)분" }
        return "\(minutes)분"
    }
}
