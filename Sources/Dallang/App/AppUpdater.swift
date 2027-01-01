import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

/// Looks for a newer Dallang once a day and says so in the notch. Installing
/// always starts with the user's click; Sparkle then shows what's new and does
/// the rest.
///
/// Without `SUPublicEDKey` in Info.plist nothing starts: updates could not be
/// verified. The tests are built without Sparkle, hence `canImport`.
@MainActor
final class AppUpdater: NSObject, ObservableObject {
    static let shared = AppUpdater()

    /// A newer version waiting for the user.
    @Published private(set) var newVersion: String?
    @Published private(set) var isAvailable = false

    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    #endif

    private override init() { super.init() }

    func start() {
        #if canImport(Sparkle)
        guard controller == nil,
              let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String, !key.isEmpty else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        isAvailable = true
        #endif
    }

    var checksAutomatically: Bool {
        get {
            #if canImport(Sparkle)
            return controller?.updater.automaticallyChecksForUpdates ?? false
            #else
            return false
            #endif
        }
        set {
            objectWillChange.send()
            #if canImport(Sparkle)
            controller?.updater.automaticallyChecksForUpdates = newValue
            #endif
        }
    }

    /// Checks now, or brings up the update that was already found.
    func check() {
        #if canImport(Sparkle)
        controller?.checkForUpdates(nil)
        #endif
    }
}

#if canImport(Sparkle)
// Sparkle calls these on the main thread.
extension AppUpdater: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Found by itself: tell in the notch instead of opening a window over the user's work.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        MainActor.assumeIsolated {
            newVersion = version
            NotchAlertCoordinator.shared.show(
                NotchAlert(style: .symbol("arrow.down"), title: "새 버전 \(version)", detail: "설정에서 업데이트", value: version),
                duration: 6)
        }
    }

    /// Installed, skipped or put off. Put off: tomorrow's check finds it again.
    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { newVersion = nil }
    }
}
#endif
