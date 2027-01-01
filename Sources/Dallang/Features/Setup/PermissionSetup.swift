import AppKit
import CoreBluetooth
import EventKit
import SwiftUI
import UserNotifications

/// The features that need a macOS permission, in the order they are shown.
enum PermissionItem: String, CaseIterable, Identifiable {
    case mediaKeys, calendar, weather, bluetooth, notifications, downloads, screen

    /// The first-run screen: not the screen recording, which only one feature
    /// needs and which macOS asks about again and again.
    static let firstRun = allCases.filter { $0 != .screen }

    var id: String { rawValue }

    /// Asked one after another. Accessibility comes last: it is the only one
    /// that sends the user to System Settings.
    static func order(_ wanted: Set<PermissionItem>) -> [PermissionItem] {
        (allCases.filter { $0 != .mediaKeys } + [.mediaKeys]).filter(wanted.contains)
    }

    var title: String {
        switch self {
        case .mediaKeys: return "볼륨·밝기 키를 노치에 표시"
        case .calendar: return "다음 일정"
        case .weather: return "지금 있는 곳의 날씨"
        case .bluetooth: return "블루투스 연결 알림"
        case .notifications: return "AI 작업 완료 알림"
        case .downloads: return "다운로드 중 잠자기 방지"
        case .screen: return "Dock 미리보기"
        }
    }

    /// Permission name · why it is needed.
    var reason: String {
        switch self {
        case .mediaKeys: return "손쉬운 사용 · 볼륨과 밝기 키를 누른 걸 알아채요"
        case .calendar: return "캘린더 · 오늘 일정을 읽어요"
        case .weather: return "위치 · 약 1km로 뭉뚱그려 날씨 서버에 보내요"
        case .bluetooth: return "블루투스 · 기기 연결과 해제만 봐요"
        case .notifications: return "알림 · 작업이 끝나거나 답을 기다리면 알려줘요"
        case .downloads: return "다운로드 폴더 · 받는 중인 파일만 봐요"
        case .screen: return "화면 기록 · 창 모습을 작은 그림으로 보여줘요"
        }
    }

    /// Everything it is for; `title` is what the first screen turns on.
    var uses: String {
        switch self {
        case .mediaKeys: return "볼륨·밝기 표시, Dock 미리보기, ⌘Tab 창 전환"
        case .screen: return "Dock 미리보기와 ⌘Tab 창 전환"
        case .downloads: return "다운로드 진행 표시와 다운로드 중 잠자기 방지"
        default: return title
        }
    }

    /// The two halves of `reason`.
    var permissionName: String { reason.components(separatedBy: " · ")[0] }
    var purpose: String { reason.components(separatedBy: " · ").dropFirst().joined(separator: " · ") }

    /// What to do right now, where the macOS prompt is easy to miss.
    func hint(_ status: PermissionStatus) -> String? {
        switch (self, status) {
        case (.notifications, .asking): return "화면 오른쪽 위에 뜬 알림에서 허용을 눌러 주세요"
        case (.notifications, .needsSwitch): return "알림 센터에서 허용하거나, 설정을 열어 켜 주세요"
        case (.notifications, .denied): return "설정을 열어 ‘알림 허용’을 켜 주세요"
        case (.mediaKeys, .needsSwitch): return "시스템 설정에서 Dallang을 켜면 바로 시작돼요"
        default: return nil
        }
    }

    var icon: String {
        switch self {
        case .mediaKeys: return "speaker.wave.2.fill"
        case .calendar: return "calendar"
        case .weather: return "cloud.sun.fill"
        case .bluetooth: return "headphones"
        case .notifications: return "bell.badge.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .screen: return "dock.rectangle"
        }
    }

    var color: Color {
        switch self {
        case .mediaKeys: return Color(nsColor: .systemPink)
        case .calendar: return Color(nsColor: .systemRed)
        case .weather: return Color(nsColor: .systemTeal)
        case .bluetooth: return Color(nsColor: .systemBlue)
        case .notifications: return Color(nsColor: .systemPurple)
        case .downloads: return Color(nsColor: .systemBrown)
        case .screen: return Color(nsColor: .systemGray)
        }
    }

    /// Where a "no" can be changed later.
    var settingsLink: String {
        let privacy = "x-apple.systempreferences:com.apple.preference.security?Privacy_"
        switch self {
        case .mediaKeys: return privacy + "Accessibility"
        case .calendar: return privacy + "Calendars"
        case .weather: return privacy + "LocationServices"
        case .bluetooth: return privacy + "Bluetooth"
        case .notifications:
            // Straight to Dallang's own page instead of the list of every app.
            return "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id="
                + (Bundle.main.bundleIdentifier ?? "io.github.rlarbals1210.dallang")
        case .downloads: return privacy + "FilesAndFolders"
        case .screen: return privacy + "ScreenCapture"
        }
    }
}

/// `.needsSwitch`: asked, and now up to the user: a switch in System Settings,
/// or a notification request that slid away unanswered.
enum PermissionStatus { case notAsked, asking, needsSwitch, denied, allowed }

/// First-run screen: explains each permission and asks for the chosen ones in
/// one go. macOS shows its own prompt for every one of them; nothing here can
/// answer those for the user.
@MainActor
final class PermissionSetup: ObservableObject {
    @Published var wanted: Set<PermissionItem>
    @Published private var results: [PermissionItem: PermissionStatus] = [:]
    /// "한 번에 허용" was pressed: the switches give way to results.
    @Published private(set) var started = false
    @Published private(set) var finished = false

    private var run: Task<Void, Never>?
    private var bluetoothPrompt: CBCentralManager?

    /// `fresh`: Dallang was never used on this Mac, so everything starts on.
    /// Otherwise the switches show what is on now.
    init(fresh: Bool) {
        wanted = fresh ? Set(PermissionItem.firstRun) : Set(PermissionItem.firstRun.filter { Self.isOn($0) })
    }

    func status(_ item: PermissionItem) -> PermissionStatus { results[item] ?? .notAsked }

    // MARK: Asking

    func allowAll() {
        guard !started else { return }
        started = true
        run = Task { [weak self] in await self?.askInTurn() }
    }

    /// Asks for one permission, from Settings → 권한.
    func request(_ item: PermissionItem) {
        guard status(item) != .asking else { return }
        results[item] = .asking
        run = Task { [weak self] in
            guard let answer = await self?.ask(item) else { return }
            self?.results[item] = answer
        }
    }

    func cancel() {
        run?.cancel()
        run = nil
        bluetoothPrompt = nil
    }

    private func askInTurn() async {
        for item in PermissionItem.firstRun where !wanted.contains(item) { Self.turn(item, on: false) }
        await refresh()
        for item in PermissionItem.order(wanted) {
            guard !Task.isCancelled else { return }
            // Already answered: macOS would not ask again.
            if status(item) != .allowed, status(item) != .denied {
                results[item] = .asking
                results[item] = await ask(item)
            }
            guard !Task.isCancelled else { return }
            // A refused feature stays off instead of complaining in the notch.
            // The volume keys start by themselves once the switch is on.
            Self.turn(item, on: status(item) == .allowed || status(item) == .needsSwitch)
        }
        finished = true
    }

    private func ask(_ item: PermissionItem) async -> PermissionStatus {
        switch item {
        case .mediaKeys:
            MediaKeyInterceptor.shared.requestPermission()
            return AXIsProcessTrusted() ? .allowed : .needsSwitch
        case .calendar:
            CalendarManager.shared.requestAccess()
            await answered { !CalendarManager.shared.isRequestingAccess && EKEventStore.authorizationStatus(for: .event) != .notDetermined }
        case .weather:
            WeatherService.shared.requestAccess()
            await answered { WeatherService.shared.access != .notAsked }
        case .bluetooth:
            bluetoothPrompt = CBCentralManager(delegate: nil, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            await answered { CBCentralManager.authorization != .notDetermined }
            bluetoothPrompt = nil
        case .notifications:
            // The request is a banner that slides away; its answer can come
            // much later, so don't wait for the call itself.
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
            for _ in 0..<40 where !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                if let now = await current(.notifications), now != .notAsked { return now }
            }
            return .needsSwitch // no answer is not a "no"; refresh() notices a later one
        case .downloads:
            return await Self.canReadDownloads() ? .allowed : .denied
        case .screen:
            return CGRequestScreenCaptureAccess() ? .allowed : .needsSwitch
        }
        return await current(item) ?? .notAsked
    }

    /// Waits for the macOS prompt; gives up after two minutes so one that
    /// never shows can't block the rest.
    private func answered(_ condition: () -> Bool) async {
        for _ in 0..<600 where !Task.isCancelled && !condition() {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    // MARK: State

    /// Notices switches flipped in System Settings while a page is open.
    func follow() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    /// Picks up changes made in System Settings.
    func refresh() async {
        for item in PermissionItem.allCases where status(item) != .asking {
            guard let now = await current(item), status(item) != .asking else { continue }
            if now == .notAsked, status(item) == .needsSwitch { continue }
            if status(item) != now { results[item] = now }
        }
    }

    /// Nil when macOS can't tell without asking.
    private func current(_ item: PermissionItem) async -> PermissionStatus? {
        switch item {
        case .mediaKeys:
            return AXIsProcessTrusted() ? .allowed : .notAsked
        case .calendar:
            switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess: return .allowed
            case .notDetermined: return .notAsked
            default: return .denied
            }
        case .weather:
            switch WeatherService.shared.access {
            case .allowed: return .allowed
            case .notAsked: return .notAsked
            case .denied: return .denied
            }
        case .bluetooth:
            switch CBCentralManager.authorization {
            case .allowedAlways: return .allowed
            case .notDetermined: return .notAsked
            default: return .denied
            }
        case .notifications:
            switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
            case .notDetermined: return .notAsked
            case .denied: return .denied
            default: return .allowed
            }
        case .downloads:
            // Looking is what makes macOS ask, so only when it is in use anyway.
            guard Self.isOn(.downloads) else { return nil }
            return await Self.canReadDownloads() ? .allowed : .denied
        case .screen:
            // macOS doesn't say whether it was asked before.
            return AppWindows.canCapture ? .allowed : .notAsked
        }
    }

    private nonisolated static func canReadDownloads() async -> Bool {
        await Task.detached(priority: .userInitiated) {
            guard let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return false }
            return (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
        }.value
    }

    // MARK: The features themselves

    static func isOn(_ item: PermissionItem) -> Bool {
        let defaults = UserDefaults.standard
        switch item {
        case .mediaKeys: return SettingsStore.shared.replaceSystemHUD
        case .calendar: return defaults.bool(forKey: NotchInfoItem.calendarKey)
        case .weather: return defaults.bool(forKey: NotchInfoItem.weatherKey)
        case .bluetooth: return defaults.bool(forKey: "systemEvents.bluetoothLiveActivity")
        case .notifications: return SettingsStore.shared.agentsNotify
        case .downloads: return AwakeManager.shared.autoForDownloads || defaults.bool(forKey: DownloadMonitor.enabledKey)
        case .screen: return defaults.bool(forKey: DockPreview.enabledKey) || defaults.bool(forKey: WindowSwitcher.enabledKey)
        }
    }

    /// By any feature, not only the one the first-run screen turns on.
    static func isUsed(_ item: PermissionItem) -> Bool {
        isOn(item) || (item == .mediaKeys && isOn(.screen))
    }

    private static func turn(_ item: PermissionItem, on: Bool) {
        guard isOn(item) != on else { return }
        let defaults = UserDefaults.standard
        switch item {
        case .mediaKeys: SettingsStore.shared.replaceSystemHUD = on
        case .calendar: defaults.set(on, forKey: NotchInfoItem.calendarKey)
        case .weather: defaults.set(on, forKey: NotchInfoItem.weatherKey)
        case .bluetooth: defaults.set(on, forKey: "systemEvents.bluetoothLiveActivity")
        case .notifications: SettingsStore.shared.agentsNotify = on
        case .downloads: AwakeManager.shared.autoForDownloads = on
        case .screen: break // not on that screen
        }
    }
}
