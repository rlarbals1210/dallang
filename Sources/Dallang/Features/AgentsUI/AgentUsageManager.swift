import Foundation
import Combine
import AppKit
import Network

// MARK: - Model

/// One quota window (5-hour, weekly, model-scoped weekly, …).
struct AgentUsageWindow: Identifiable, Equatable {
    let id: String
    let label: String
    /// 0…100
    let percent: Double
    let resetsAt: Date?
}

struct AgentProviderUsage: Equatable {
    var windows: [AgentUsageWindow]
    /// Codex credits balance (1 credit ≈ $0.04), when reported.
    var creditsBalance: Double?
    var fetchedAt: Date
}

enum AgentUsageStatus: Equatable {
    case idle
    case loading
    case loaded
    /// Data is present but the last refresh failed (or data is old) — dim it.
    case stale(String)
    /// No data at all; message + recovery hint for the UI.
    case error(String, recovery: String)

    var isError: Bool {
        if case .error = self { return true }
        return false
    }

    var isStale: Bool {
        if case .stale = self { return true }
        return false
    }
}

// MARK: - Manager

/// Keeps the Claude and Codex plan limits fresh by asking the installed CLIs
/// (`ClaudeUsageClient`, `CodexUsageClient`); Dallang never reads their logins.
/// Refreshes on demand, after agent work, and every 300 s while the panel is
/// visible, backing off after failures. Never prompts — the UI shows a
/// recovery hint instead.
@MainActor
final class AgentUsageManager: ObservableObject {
    static let shared = AgentUsageManager()

    @Published private(set) var claudeUsage: AgentProviderUsage?
    @Published private(set) var claudeStatus: AgentUsageStatus = .idle
    @Published private(set) var codexUsage: AgentProviderUsage?
    @Published private(set) var codexStatus: AgentUsageStatus = .idle

    /// Account labels for the settings view, from each CLI's last answer.
    @Published private(set) var claudeAccountLabel: String?
    @Published private(set) var codexAccountLabel: String?

    private var refreshTimer: Timer?
    private var panels = Set<ObjectIdentifier>()
    private var completionTasks = [AgentProvider: Task<Void, Never>]()
    private var firstCompletion = [AgentProvider: Date]()
    private var pending = Set<AgentProvider>()
    private var wakeObserver: NSObjectProtocol?
    private var monitor: NWPathMonitor?
    private var offline = false
    private var networkFailures = Set<AgentProvider>()
    private var consecutiveNetworkFailures = [AgentProvider: Int]()
    private(set) var windowShapes = [AgentProvider: String]()
    private var requestTimes = [AgentProvider: [Date]]()

    func hourlyAttempts(_ provider: AgentProvider, now: Date = Date()) -> Int {
        (requestTimes[provider] ?? []).filter { now.timeIntervalSince($0) < 3600 }.count
    }
    private var lastAttempt = [AgentProvider: Date]()
    private var responseCodes = [AgentProvider: Int]()
    private var partial = Set<AgentProvider>()
    private(set) var diagnostics: [String] = []
    private func record(_ provider: AgentProvider, _ reason: String) {
        let last = provider == .claude ? claudeUsage?.fetchedAt : codexUsage?.fetchedAt
        diagnostics.append("\(Date()) \(provider.rawValue) \(reason) requests1h=\(hourlyAttempts(provider)) \(windowShapes[provider] ?? "") attempt=\(String(describing: lastAttempt[provider])) success=\(String(describing: last)) retry=\(String(describing: backoffUntil[provider]))")
        if diagnostics.count > 50 { diagnostics.removeFirst() }
    }
    @Published private(set) var inFlight: Set<AgentProvider> = []
    private var backoffUntil: [AgentProvider: Date] = [:]
    private var backoffInterval: [AgentProvider: TimeInterval] = [:]
    /// Providers whose last fetch hit 429 — "다시 시도" must not hammer them.
    private var rateLimited: Set<AgentProvider> = []

    private let refreshInterval: TimeInterval = 300
    /// Data older than this is presented as stale even without a failed refresh.
    private let staleAfter: TimeInterval = 1200
    private let baseBackoff: TimeInterval = 60
    private let maxBackoff: TimeInterval = 3600

    // Display and background quota checks share one opt-out per provider.
    // Session hooks and the sleep-prevention state machine are independent.
    private let defaults: UserDefaults
    @Published private(set) var enabledProviders: [AgentProvider]
    private var requests = [AgentProvider: Task<Void, Never>]()

    private static func preference(_ provider: AgentProvider) -> String {
        "agents.usage.\(provider.rawValue).enabled"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabledProviders = [AgentProvider.claude, .codex].filter {
            defaults.object(forKey: Self.preference($0)) as? Bool ?? true
        }
    }

    func isEnabled(_ provider: AgentProvider) -> Bool { enabledProviders.contains(provider) }

    func setEnabled(_ enabled: Bool, for provider: AgentProvider) {
        guard enabled != isEnabled(provider) else { return }
        defaults.set(enabled, forKey: Self.preference(provider))
        enabledProviders = [AgentProvider.claude, .codex].filter {
            $0 == provider ? enabled : enabledProviders.contains($0)
        }
        if monitor != nil { scheduleTimer() }
        if enabled {
            if let deadline = backoffUntil[provider], deadline > Date() {
                // Disabling cancels the task, but the original deadline still applies.
                scheduleRetry(provider, at: deadline)
                if rateLimitedUntil(provider) != nil { rateLimitFailure(provider) }
            } else {
                refreshProvider(provider, force: false, trigger: "enabled")
            }
            return
        }
        requests.removeValue(forKey: provider)?.cancel()
        completionTasks.removeValue(forKey: provider)?.cancel()
        retryTasks.removeValue(forKey: provider)?.cancel()
        firstCompletion[provider] = nil
        pending.remove(provider)
        inFlight.remove(provider)
        lastAttempt[provider] = nil
        // Keep the server's backoff across an off/on toggle.
        if provider == .claude {
            claudeUsage = nil
            claudeStatus = .idle
            claudeAccountLabel = nil
        } else {
            codexUsage = nil
            codexStatus = .idle
            codexAccountLabel = nil
        }
        UsageLimitMonitor.shared.reset(provider)
    }

    // MARK: Public API

    func start() {
        guard monitor == nil else { return }
        let path = NWPathMonitor()
        monitor = path
        path.pathUpdateHandler = { [weak self] status in
            let unavailable = status.status == .unsatisfied
            Task { @MainActor in
                self?.networkChanged(unavailable: unavailable)
            }
        }
        path.start(queue: DispatchQueue(label: "dallang.usage.network"))
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.resumeAfterWake() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.refreshIfNeeded() }
        scheduleTimer()
    }

    private func networkChanged(unavailable: Bool) {
        let recovered = offline && !unavailable
        offline = unavailable
        if recovered { resumeAfterWake() }
    }

    private func resumeAfterWake() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, !self.offline else { return }
            for provider in [AgentProvider.claude, .codex] {
                if self.networkFailures.remove(provider) != nil && self.rateLimitedUntil(provider) == nil {
                    self.clearBackoff(provider)
                }
                self.refreshProvider(provider, force: false, trigger: "resume")
            }
        }
    }

    func setPanelVisible(_ visible: Bool, panel: ObjectIdentifier) {
        let wasEmpty = panels.isEmpty
        if visible { panels.insert(panel) } else { panels.remove(panel) }
        if wasEmpty != panels.isEmpty { scheduleTimer() }
        if visible { refreshIfNeeded() }
    }

    private func scheduleTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        guard !enabledProviders.isEmpty else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: panels.isEmpty ? 600 : refreshInterval, repeats: true) { _ in
            MainActor.assumeIsolated { AgentUsageManager.shared.refreshIfNeeded() }
        }
        timer.tolerance = 15
        refreshTimer = timer
    }

    nonisolated static func completionDelay(first: Date, now: Date) -> TimeInterval {
        min(20, max(0, 60 - now.timeIntervalSince(first)))
    }

    func finished(_ provider: AgentProvider) {
        guard isEnabled(provider) else { return }
        let now = Date()
        let start = firstCompletion[provider] ?? now
        firstCompletion[provider] = start
        completionTasks[provider]?.cancel()
        let delay = Self.completionDelay(first: start, now: now)
        completionTasks[provider] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.firstCompletion[provider] = nil
            if self.inFlight.contains(provider) {
                self.pending.insert(provider)
            } else {
                self.refreshProvider(provider, force: false, trigger: "completion")
            }
        }
    }

    /// Refresh both providers (respects backoff unless `force`).
    func refresh(force: Bool = false) {
        refreshProvider(.claude, force: force)
        refreshProvider(.codex, force: force)
    }

    func refreshIfNeeded() {
        let now = Date()
        let claudeOld = claudeUsage.map { now.timeIntervalSince($0.fetchedAt) > 60 } ?? true
        let codexOld = codexUsage.map { now.timeIntervalSince($0.fetchedAt) > 60 } ?? true
        if claudeOld { refreshProvider(.claude, force: false) }
        if codexOld { refreshProvider(.codex, force: false) }
    }

    /// Retry button in the UI: clears backoff and refetches one provider.
    func retry(_ provider: AgentProvider) {
        guard isEnabled(provider) else { return }
        if rateLimitedUntil(provider) != nil { rateLimitFailure(provider); return }
        retryTasks.removeValue(forKey: provider)?.cancel()
        backoffUntil[provider] = nil
        backoffInterval[provider] = nil
        refreshProvider(provider, force: true)
    }

    nonisolated static func accountLabel(_ text: String, plan: String?) -> String {
        guard let plan, !plan.isEmpty else { return text }
        return "\(text) (\(plan))"
    }

    /// While a 429 back-off is running: when it ends (nil otherwise).
    func rateLimitedUntil(_ provider: AgentProvider) -> Date? {
        guard rateLimited.contains(provider), let until = backoffUntil[provider], until > Date() else { return nil }
        return until
    }

    /// True when the given provider's data should render dimmed.
    func isStale(_ provider: AgentProvider) -> Bool {
        let usage = provider == .claude ? claudeUsage : codexUsage
        let status = provider == .claude ? claudeStatus : codexStatus
        if status.isStale { return true }
        if let usage, Date().timeIntervalSince(usage.fetchedAt) > staleAfter { return true }
        return false
    }

    // MARK: Refresh plumbing

    private func completionAllowed(_ provider: AgentProvider, at now: Date) -> Bool {
        guard let last = (provider == .claude ? claudeUsage : codexUsage)?.fetchedAt else { return true }
        return now.timeIntervalSince(last) >= 90
    }

    private func refreshProvider(_ provider: AgentProvider, force: Bool, trigger: String = "timer/open") {
        guard isEnabled(provider) else { return }
        let reason = force ? "manual" : trigger
        if offline { record(provider, reason + " offline"); return }
        if inFlight.contains(provider) { record(provider, reason + " inFlight"); return }
        if rateLimitedUntil(provider) != nil { record(provider, reason + " limited"); return }
        if !force, let until = backoffUntil[provider], until > Date() { record(provider, reason + " deferred"); return }
        if let attempt = lastAttempt[provider], Date().timeIntervalSince(attempt) < 2 { return }
        if trigger == "completion", !completionAllowed(provider, at: Date()) { return }
        networkFailures.remove(provider)
        lastAttempt[provider] = Date()
        responseCodes[provider] = nil
        partial.remove(provider)
        let before = provider == .claude ? claudeUsage?.windows : codexUsage?.windows
        inFlight.insert(provider)
        switch provider {
        case .claude: if claudeUsage == nil { claudeStatus = .loading }
        case .codex: if codexUsage == nil { codexStatus = .loading }
        }
        requests[provider] = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            await self.fetch(provider)
            guard !Task.isCancelled else { return }
            self.requests[provider] = nil
            self.inFlight.remove(provider)
            let after = provider == .claude ? self.claudeUsage?.windows : self.codexUsage?.windows
            self.record(provider, "\(reason) http=\(self.responseCodes[provider] ?? 0) changed=\(before != after) partial=\(self.partial.contains(provider))")
            if self.pending.remove(provider) != nil { self.finished(provider) }
        }
    }

    private var retryTasks: [AgentProvider: Task<Void, Never>] = [:]

    private func deferRetry(_ provider: AgentProvider, seconds: TimeInterval) {
        let delay = seconds.isFinite ? max(1, seconds) : 600
        let deadline = Date().addingTimeInterval(delay)
        backoffUntil[provider] = deadline
        scheduleRetry(provider, at: deadline)
    }

    private func scheduleRetry(_ provider: AgentProvider, at deadline: Date) {
        let delay = max(0, deadline.timeIntervalSinceNow)
        retryTasks[provider]?.cancel()
        guard delay < 86400 else { return }
        retryTasks[provider] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay + 0.5))
            guard !Task.isCancelled, let self, self.backoffUntil[provider] == deadline else { return }
            self.refreshProvider(provider, force: false, trigger: "retry")
        }
    }

    private func scheduleBackoff(_ provider: AgentProvider, minimum: TimeInterval = 0) {
        let interval = max(backoffInterval[provider] ?? baseBackoff, minimum)
        deferRetry(provider, seconds: interval)
        backoffInterval[provider] = min(interval * 2, minimum > 0 ? maxBackoff : 600)
    }

    private func clearBackoff(_ provider: AgentProvider) {
        retryTasks.removeValue(forKey: provider)?.cancel()
        backoffUntil[provider] = nil
        backoffInterval[provider] = nil
        rateLimited.remove(provider)
    }

    private func rateLimitFailure(_ provider: AgentProvider) {
        let seconds = max((backoffUntil[provider] ?? Date()).timeIntervalSinceNow, 0)
        let minutes = max(Int((min(seconds, 31536000) / 60).rounded(.up)), 1)
        failure(provider, "사용량 조회 요청 제한됨",
                recovery: "약 \(minutes)분 뒤 자동으로 다시 확인해요. 그 전에 다시 시도하면 제한이 길어질 수 있어요.")
    }

    private func failure(_ provider: AgentProvider, _ message: String, recovery: String) {
        let existing = provider == .claude ? claudeUsage : codexUsage
        let status: AgentUsageStatus = existing != nil
            ? .stale(message)
            : .error(message, recovery: recovery)
        switch provider {
        case .claude: claudeStatus = status
        case .codex: codexStatus = status
        }
    }

    private func valid(_ windows: [AgentUsageWindow], _ provider: AgentProvider) -> Bool {
        let previous = provider == .claude ? claudeUsage : codexUsage
        let primary = provider == .claude ? "five_hour" : "primary_window"
        let weekly = provider == .claude ? "seven_day" : "secondary_window"
        var required: Set<String> = []
        if previous?.windows.contains(where: { $0.id == primary }) == true { required.insert(primary) }
        for w in previous?.windows ?? [] where w.id == weekly && (w.resetsAt ?? .distantPast) > Date() {
            required.insert(weekly)
        }
        guard required.isSubset(of: Set(windows.map(\.id))) else {
            partial.insert(provider)
            failure(provider, "사용량 응답 일부 누락", recovery: "다음 자동 갱신을 기다려 주세요.")
            return false
        }
        return true
    }

    private func noteAttempt(_ provider: AgentProvider, now: Date = Date()) {
        requestTimes[provider] = (requestTimes[provider] ?? []).filter { now.timeIntervalSince($0) < 3600 } + [now]
    }

    private func received(_ provider: AgentProvider, code: Int?) {
        responseCodes[provider] = code
        if code != 429, rateLimited.contains(provider) { clearBackoff(provider) }
        if code != nil { consecutiveNetworkFailures[provider] = nil }
    }

    private func networkError(_ provider: AgentProvider) {
        received(provider, code: nil)
        let delays: [TimeInterval] = [30, 60, 120, 300]
        let index = min(consecutiveNetworkFailures[provider] ?? 0, delays.count - 1)
        consecutiveNetworkFailures[provider] = index + 1
        networkFailures.insert(provider)
        deferRetry(provider, seconds: delays[index])
    }

    // MARK: Fetch

    private func fetch(_ provider: AgentProvider) async {
        noteAttempt(provider)
        let outcome = await Task.detached(priority: .utility) {
            provider == .claude ? ClaudeUsageClient.fetch() : CodexUsageClient.fetch()
        }.value
        guard !Task.isCancelled, isEnabled(provider) else { return }
        let name = provider == .claude ? "Claude Code" : "Codex"

        switch outcome {
        case .loaded(let reading):
            received(provider, code: 200)
            setAccount(Self.accountLabel("\(name)로 로그인됨", plan: reading.plan), provider)
            windowShapes[provider] = "windows=\(reading.windows.map(\.id).joined(separator: "+"))"
            guard valid(reading.windows, provider) else { return }
            let usage = AgentProviderUsage(
                windows: reading.windows, creditsBalance: reading.credits, fetchedAt: Date())
            switch provider {
            case .claude: claudeUsage = usage; claudeStatus = .loaded
            case .codex: codexUsage = usage; codexStatus = .loaded
            }
            clearBackoff(provider)
        case .notInstalled:
            setAccount(nil, provider)
            failure(provider, "\(name)를 찾을 수 없어요", recovery: provider == .claude
                    ? "Claude Code를 설치하고 로그인하면 사용량을 볼 수 있어요."
                    : "ChatGPT 앱이나 Codex를 설치하고 로그인하면 사용량을 볼 수 있어요.")
        case .needsLogin:
            received(provider, code: 401)
            setAccount(nil, provider)
            failure(provider, "\(name) 로그인이 필요해요", recovery: provider == .claude
                    ? "터미널에서 claude를 실행하고 /login으로 로그인한 뒤 다시 시도하세요. API 키로 쓰면 한도가 없어요."
                    : "ChatGPT 앱이나 터미널의 codex login으로 로그인한 뒤 다시 시도하세요.")
        case .outdated:
            failure(provider, "\(name) 업데이트가 필요해요",
                    recovery: "최신 버전으로 업데이트한 뒤 다시 시도하세요.")
        case .limited:
            received(provider, code: 429)
            scheduleBackoff(provider, minimum: 300)
            rateLimited.insert(provider)
            rateLimitFailure(provider)
        case .failed:
            if provider == .claude {
                // Claude Code does not say whether it was a rate limit, so
                // slow down as if it might be.
                received(provider, code: nil)
                networkFailures.insert(provider)
                scheduleBackoff(provider)
            } else {
                networkError(provider)
            }
            failure(provider, "\(provider.displayName) 사용량을 받지 못했어요",
                    recovery: "인터넷 연결을 확인하세요. 잠시 뒤 자동으로 다시 확인해요.")
        }
    }

    private func setAccount(_ label: String?, _ provider: AgentProvider) {
        if provider == .claude { claudeAccountLabel = label } else { codexAccountLabel = label }
    }
}
