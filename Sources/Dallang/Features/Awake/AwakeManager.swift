import AppKit
import Combine
import Foundation
import IOKit.ps
import IOKit.pwr_mgt

/// Keeps the Mac awake.
///
/// - Manual (coffee cup): stays on until turned off or its timer ends.
/// - Automatic: while a Claude Code / Codex session is working, or while a
///   browser download is in progress (partial file in ~/Downloads). Turns off
///   by itself when those end — never touches a manual session.
/// - Lid closed: optionally (off by default) also keeps it awake with the lid shut
///   (`pmset disablesleep`, through a one-time sudoers rule for that single
///   command). Always undone when nothing needs it, on quit, on the next
///   launch after a crash, and on battery below 20 %.
@MainActor
final class AwakeManager: ObservableObject {
    static let shared = AwakeManager()

    /// Manual mode (the coffee cup).
    @Published private(set) var isActive = false
    /// Manual timer end; nil = until turned off.
    @Published private(set) var endsAt: Date?
    @Published var keepDisplayOn: Bool {
        didSet {
            UserDefaults.standard.set(keepDisplayOn, forKey: "awake.keepDisplayOn")
            apply()
        }
    }
    /// Also stay awake with the lid closed (needs the one-time setup).
    @Published var keepAwakeWhenLidClosed: Bool {
        didSet {
            UserDefaults.standard.set(keepAwakeWhenLidClosed, forKey: "awake.lidClosed")
            apply()
        }
    }
    @Published var autoForAgents: Bool {
        didSet { UserDefaults.standard.set(autoForAgents, forKey: "awake.autoAgents"); evaluateAuto() }
    }
    @Published var autoForDownloads: Bool {
        didSet { UserDefaults.standard.set(autoForDownloads, forKey: "awake.autoDownloads"); evaluateAuto() }
    }

    /// Why it's on automatically, e.g. ["Codex 작업 중", "다운로드 중 (2개)"].
    @Published private(set) var autoReasons: [String] = []
    /// True while lid-closed awake is actually applied.
    @Published private(set) var lidModeApplied = false
    /// The sudoers rule for pmset is installed.
    @Published private(set) var lidSetupDone = false
    /// Battery guard released everything (shown in the tooltip).
    @Published private(set) var stoppedForLowBattery = false

    var isAutoActive: Bool { !autoReasons.isEmpty && !autoPaused }
    /// Automatic mode was turned off by hand. Lasts until the current work ends.
    @Published private(set) var autoPaused = false
    /// Anything keeping the Mac awake right now.
    var isEffectivelyAwake: Bool { (isActive || isAutoActive) && !stoppedForLowBattery }

    private var assertionID: IOPMAssertionID = 0
    private var expiryTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var pollTimer: Timer?
    private var started = false
    private var downloadsCount = 0
    private var lowBatteryTriggered = false
    private var scanning = false

    private static let sudoersPath = "/etc/sudoers.d/dallang-pmset"
    private static let lidFlagKey = "awake.lidSetByApp"
    private let lowBatteryPercent = 20

    private init() {
        let defaults = UserDefaults.standard
        keepDisplayOn = defaults.bool(forKey: "awake.keepDisplayOn")
        // Off until chosen. Existing setups keep it: they have the rule.
        keepAwakeWhenLidClosed = defaults.object(forKey: "awake.lidClosed") as? Bool
            ?? FileManager.default.fileExists(atPath: Self.sudoersPath)
        autoForAgents = defaults.object(forKey: "awake.autoAgents") as? Bool ?? true
        autoForDownloads = defaults.object(forKey: "awake.autoDownloads") as? Bool ?? true
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        lidSetupDone = FileManager.default.fileExists(atPath: Self.sudoersPath)
        // Crash safety: a previous run left lid-closed awake on → undo it.
        if UserDefaults.standard.bool(forKey: Self.lidFlagKey) {
            setDisableSleep(false)
        }

        AgentSessionStore.shared.$desktopBusy
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { AwakeManager.shared.evaluateAuto() } }
            .store(in: &cancellables)

        AgentSessionStore.shared.$sessions
            .receive(on: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { AwakeManager.shared.evaluateAuto() } }
            .store(in: &cancellables)

        // Downloads folder, agent idle timeouts and battery: every 3 s.
        let timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { AwakeManager.shared.scanDownloads(); AwakeManager.shared.evaluateAuto() }
        }
        timer.tolerance = 1
        pollTimer = timer
        scanDownloads()
        evaluateAuto()
    }

    /// Call from applicationWillTerminate.
    func shutdown() {
        release()
        if lidModeApplied || UserDefaults.standard.bool(forKey: Self.lidFlagKey) {
            setDisableSleep(false)
        }
    }

    // MARK: Manual

    /// Start (or restart) manual mode for `duration` seconds; nil = until stopped.
    func start(duration: TimeInterval?) {
        endsAt = duration.map { Date().addingTimeInterval($0) }
        isActive = true
        stoppedForLowBattery = false
        expiryTask?.cancel()
        if let duration {
            expiryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.stop()
            }
        }
        apply()
    }

    func stop() {
        expiryTask?.cancel()
        expiryTask = nil
        isActive = false
        endsAt = nil
        apply()
    }

    /// Double-click on the notch. On by hand: off, also what would keep it on
    /// automatically. Otherwise on by hand, where a time can be set; over
    /// automatic mode too.
    func toggle() {
        if Self.turnsOff(byHand: isActive, awake: isEffectivelyAwake) {
            autoPaused = !autoReasons.isEmpty
            stop()
        } else {
            start(duration: nil)
        }
    }

    nonisolated static func turnsOff(byHand: Bool, awake: Bool) -> Bool { byHand && awake }

    // MARK: Time left (manual mode)

    /// Whole minutes until manual mode ends; nil = no limit, or off.
    func minutesLeft(at now: Date = Date()) -> Int? {
        guard isActive, let endsAt else { return nil }
        return max(Int((endsAt.timeIntervalSince(now) / 60).rounded(.up)), 1)
    }

    /// Changes the time from now on. Turns manual mode on when a time is chosen.
    func setTime(_ minutes: Int?) {
        guard minutes != minutesLeft() else { return }
        start(duration: minutes.map { TimeInterval($0) * 60 })
    }

    func stepTime(_ direction: Int) {
        setTime(AwakeTime.step(minutesLeft(), direction))
    }

    // MARK: Automatic

    private func scanDownloads() {
        guard autoForDownloads, !scanning else { return }
        scanning = true
        Task {
            downloadsCount = await Task.detached(priority: .utility) { Self.activeDownloads() }.value
            scanning = false
            evaluateAuto()
        }
    }

    private func evaluateAuto() {
        // The expiry task pauses while the Mac sleeps; the end time doesn't.
        if isActive, let endsAt, endsAt <= Date() { stop() }
        var reasons: [String] = []

        if autoForAgents {
            let working = AgentSessionStore.shared.sessions.values.filter {
                $0.running && !$0.isStale
            }
            let providers = Set(working.map(\.provider))
            if AgentSessionStore.shared.desktopBusy { reasons.append("Claude Desktop 작업 중") }
            if providers.contains(.claude) { reasons.append("Claude Code 작업 중") }
            if providers.contains(.codex) { reasons.append("Codex 작업 중") }
        }

        if autoForDownloads {
            if downloadsCount > 0 { reasons.append("다운로드 중 (\(downloadsCount)개)") }
        }

        // Battery guard: the moment the battery drops below 20 % (unplugged),
        // release everything once. Turning it on again by hand afterwards is
        // respected; plugging in resets the guard.
        let battery = Self.batteryState()
        let low = battery.onBattery && (battery.percent ?? 100) < lowBatteryPercent
        if low, !lowBatteryTriggered {
            lowBatteryTriggered = true
            stoppedForLowBattery = true
        } else if !low, lowBatteryTriggered {
            lowBatteryTriggered = false
            stoppedForLowBattery = false
        }

        if low && !isActive { stoppedForLowBattery = true }
        if low { reasons.removeAll() }
        if reasons.isEmpty, autoPaused { autoPaused = false }
        if reasons != autoReasons { autoReasons = reasons }
        apply()
    }

    /// Browser partial files: Chrome-family .crdownload, Safari .download,
    /// Firefox .part (top level of ~/Downloads and one folder deep).
    nonisolated static func activeDownloads() -> Int {
        let fm = FileManager.default
        guard let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first,
              let top = try? fm.contentsOfDirectory(at: downloads, includingPropertiesForKeys: [.isDirectoryKey],
                                                    options: [.skipsHiddenFiles]) else { return 0 }
        let partial: Set<String> = ["crdownload", "download", "part", "partial"]
        func recent(_ url: URL) -> Bool {
            guard partial.contains(url.pathExtension.lowercased()),
                  let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return false }
            return Date().timeIntervalSince(modified) < 600
        }
        var count = 0
        for url in top {
            if recent(url) { count += 1; continue }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir, let inner = try? fm.contentsOfDirectory(atPath: url.path) {
                count += inner.filter { recent(url.appendingPathComponent($0)) }.count
            }
        }
        return count
    }

    // MARK: Applying

    private func apply() {
        let want = isEffectivelyAwake
        if want {
            reassert()
        } else {
            release()
        }
        let wantLid = want && keepAwakeWhenLidClosed && lidSetupDone
        if wantLid != lidModeApplied {
            if setDisableSleep(wantLid) { lidModeApplied = wantLid }
        }
    }

    private func reassert() {
        let type = (keepDisplayOn ? kIOPMAssertionTypePreventUserIdleDisplaySleep
                                  : kIOPMAssertionTypePreventUserIdleSystemSleep) as CFString
        // Already holding the right kind → nothing to do.
        if assertionID != 0, currentAssertionType == type as String { return }
        release()
        var id: IOPMAssertionID = 0
        let status = IOPMAssertionCreateWithName(
            type, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Dallang 잠자기 방지" as CFString, &id)
        assertionID = status == kIOReturnSuccess ? id : 0
        currentAssertionType = assertionID != 0 ? type as String : nil
    }
    private var currentAssertionType: String?

    private func release() {
        if assertionID != 0 {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
        }
        currentAssertionType = nil
    }

    // MARK: Lid closed (pmset disablesleep)

    /// One-time: installs a sudoers rule allowing ONLY
    /// `pmset -a disablesleep 0|1` without a password. Asks for the admin
    /// password once via the standard macOS prompt.
    func setUpLidClosedMode() {
        let user = NSUserName()
        let rule = "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0"
        guard user.range(of: #"^[a-zA-Z_][a-zA-Z0-9_.-]*\z"#, options: .regularExpression) != nil else { return }
        let shell = """
        set -eu
        umask 077
        tmp=$(/usr/bin/mktemp /private/etc/sudoers.d/.dallang-XXXXXX)
        trap '/bin/rm -f "$tmp"' EXIT
        /usr/bin/printf '%s\\n' '\(rule)' > "$tmp"
        /usr/sbin/chown root:wheel "$tmp"
        /bin/chmod 0440 "$tmp"
        /usr/sbin/visudo -cf "$tmp"
        /bin/mv -f "$tmp" '\(Self.sudoersPath)'
        """
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        lidSetupDone = FileManager.default.fileExists(atPath: Self.sudoersPath)
        apply()
    }

    /// Deletes that rule again and lets the lid put the Mac to sleep. Asks for
    /// the admin password; cancelling changes nothing.
    func removeLidClosedMode() {
        let ours = lidModeApplied || UserDefaults.standard.bool(forKey: Self.lidFlagKey)
        let shell = (ours ? "/usr/bin/pmset -a disablesleep 0 && " : "") + "/bin/rm -f '\(Self.sudoersPath)'"
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \"\(shell)\" with administrator privileges")?.executeAndReturnError(&error)
        lidSetupDone = FileManager.default.fileExists(atPath: Self.sudoersPath)
        guard !lidSetupDone else { return }
        UserDefaults.standard.set(false, forKey: Self.lidFlagKey)
        lidModeApplied = false
        keepAwakeWhenLidClosed = false
    }

    @discardableResult
    private func setDisableSleep(_ on: Bool) -> Bool {
        guard lidSetupDone || !on else { return false }
        if !on && !UserDefaults.standard.bool(forKey: Self.lidFlagKey) { return true }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", "/usr/bin/pmset", "-a", "disablesleep", on ? "1" : "0"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        let ok = process.terminationStatus == 0
        if ok { UserDefaults.standard.set(on, forKey: Self.lidFlagKey) }
        return ok
    }

    // MARK: Battery

    nonisolated private static func batteryState() -> (onBattery: Bool, percent: Int?) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return (false, nil)
        }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let onBattery = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSBatteryPowerValue
            let current = desc[kIOPSCurrentCapacityKey] as? Int
            let max = desc[kIOPSMaxCapacityKey] as? Int
            let percent = current.flatMap { c in max.map { m in m > 0 ? c * 100 / m : c } }
            return (onBattery, percent)
        }
        return (false, nil)
    }
}
