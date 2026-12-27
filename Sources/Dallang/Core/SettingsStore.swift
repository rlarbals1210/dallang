import SwiftUI
import Combine
import ServiceManagement

/// Central user settings, persisted via UserDefaults.
/// Feature modules should keep feature-specific keys here grouped under a MARK,
/// or use their own @AppStorage keys in their own views.
@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    // MARK: General
    @AppStorage("openOnHover") var openOnHover = true { willSet { objectWillChange.send() } }
    /// Dallang's icon in the menu bar (hidden by default — the notch's ⚙ and
    /// right-click menu cover the same actions).
    @AppStorage("ui.showMenuBarIcon") var showMenuBarIcon = false { willSet { objectWillChange.send() } }
    /// Off = only the screen with a real notch.
    @AppStorage("fakeNotchOnExternalDisplays") var showOnExternalDisplays = true { willSet { objectWillChange.send() } }
    @AppStorage("hapticFeedback") var hapticFeedback = true { willSet { objectWillChange.send() } }
    /// "video" | "always" | "never"
    @AppStorage("fullscreenHideMode") var fullscreenHideMode = "video" { willSet { objectWillChange.send() } }

    // MARK: Appearance
    /// "widget" | "black" | "artwork"
    @AppStorage("appearance.backgroundStyle") var backgroundStyle = "widget" { willSet { objectWillChange.send() } }
    /// The height always follows the content.
    @AppStorage("appearance.openWidth") var openWidth = 760.0 { willSet { objectWillChange.send() } }

    // MARK: Live activities
    @AppStorage("mediaLiveActivity") var mediaLiveActivity = true { willSet { objectWillChange.send() } }
    /// Charging, full, low power mode and low battery.
    @AppStorage("batteryLiveActivity") var batteryLiveActivity = true { willSet { objectWillChange.send() } }
    @AppStorage("agentsLiveActivity") var agentsLiveActivity = false { willSet { objectWillChange.send() } }
    @AppStorage("calendarLiveActivity") var calendarLiveActivity = true { willSet { objectWillChange.send() } }

    // MARK: HUD replacement
    /// Volume and brightness in the notch, whether changed by key or elsewhere.
    @AppStorage("replaceSystemHUD") var replaceSystemHUD = false { willSet { objectWillChange.send() } }

    // MARK: AI work
    /// Notify when it is done or waits for an answer.
    @AppStorage("agentsNotifyOnAttention") var agentsNotify = true { willSet { objectWillChange.send() } }

    // MARK: Launch at login
    struct LoginState {
        let enabled: Bool
        let note: String?

        init(_ status: SMAppService.Status, requested: Bool? = nil) {
            enabled = status == .enabled
            if status == .requiresApproval {
                note = "시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램에서 Dallang을 허용해 주세요."
            } else if let requested, requested != enabled {
                note = "로그인 시 열기를 변경하지 못했어요. 시스템 설정에서 로그인 항목을 확인해 주세요."
            } else {
                note = nil
            }
        }
    }

    var loginState: LoginState { LoginState(SMAppService.mainApp.status) }

    func setLaunchAtLogin(_ enabled: Bool) -> LoginState {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            // Read back the actual status even when the service reports an error.
            NSLog("Dallang: launch-at-login toggle failed")
        }
        return LoginState(service.status, requested: enabled)
    }
}
