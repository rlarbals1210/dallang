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
    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("Dallang: launch-at-login toggle failed: \(error)")
            }
        }
    }
}
