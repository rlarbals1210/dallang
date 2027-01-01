import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controllers: [NotchController] = []
    private var statusItem: NSStatusItem?
    private var hideMenuItem: NSMenuItem?
    private var toggleHotKey: GlobalHotKey?
    /// ⌥⌘N hides the whole island until pressed again (not persisted, so a
    /// relaunch always brings it back).
    private var manuallyHidden = false
    /// Opened by the settings window to show a change.
    private weak var previewed: NotchController?
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Not terminate: nothing has started yet, and cleaning up would touch
        // what an installed Dallang may be doing right now.
        guard InstallLocation.shouldStart() else { exit(0) }
        PermissionSetupWindow.shared.prepare()
        rebuildControllers()
        setupStatusItem()
        startManagers()
        wireIntegrations()
        // Once, after the notch has appeared.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { PermissionSetupWindow.shared.showOnce() }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rebuildControllers()
            }
        }
        NotificationCenter.default.addObserver(
            forName: .dallangOpenSettings,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.openSettings()
            }
        }
        NotificationCenter.default.addObserver(
            forName: .dallangPreviewNotch,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let on = note.object as? Bool ?? false
            MainActor.assumeIsolated {
                guard let self else { return }
                if on {
                    self.previewed = self.primaryController()
                    self.previewed?.viewModel.preview(true)
                } else {
                    self.previewed?.viewModel.preview(false)
                    self.previewed = nil
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AwakeManager.shared.shutdown()
        MicrophoneMute.shared.shutdown()
        VideoWindows.shared.shutdown()
        Desktops.removeLayers()
        AgentSessionStore.shared.stop()
    }

    // MARK: Managers

    private func startManagers() {
        AwakeManager.shared.start()
        HeadphoneBatteryWatcher.shared.start()
        MusicManager.shared.start()
        CalendarManager.shared.start()
        NotchAlertCoordinator.shared.start()
        BatteryMonitor.shared.start()
        // Shelf / to-dos / timers have no screen in the notch anymore; their
        // stores stay lazy (to-do reminders no longer fire in the background).

        HUDVolumeManager.shared.start()
        HUDBrightnessManager.shared.start()
        AudioOutputManager.shared.start()
        ExternalDisplayManager.shared.start()
        InputSourceMonitor.shared.start()
        UsageLimitMonitor.shared.start()
        StorageMonitor.shared.start()
        // Clipboard history, screenshot auto-shelving and Codex resume
        // reservations had no UI left — no longer started.
        BluetoothBatteryService.shared.start()
        MediaKeyInterceptor.shared.start()
        MicrophoneMute.shared.start()
        DownloadMonitor.shared.sync()
        DockPreview.shared.sync()
        WindowSwitcher.shared.sync()
        VideoWindows.shared.start()
        LockNotch.shared.start()

        AgentSessionStore.shared.start()
        AgentHookInstaller.shared.refreshStatus()
        AppUpdater.shared.start()

        FullscreenDetector.shared.onChange = { [weak self] in
            self?.applyFullscreenState()
        }
        FullscreenDetector.shared.start()

        // Bluetooth triggers a modal TCC prompt on first use (which blocks the
        // main thread) — never auto-start it. Start only when macOS already
        // granted access, or when the user explicitly enabled the toggle
        // (explicit = present in the persistent domain, not a registered default).
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if Self.bluetoothExplicitlyWanted {
                BluetoothMonitor.shared.start()
            }
        }
    }

    private static var bluetoothExplicitlyWanted: Bool {
        let domain = Bundle.main.bundleIdentifier.flatMap {
            UserDefaults.standard.persistentDomain(forName: $0)
        }
        guard let explicit = domain?["systemEvents.bluetoothLiveActivity"] as? Bool else {
            return false // registered default only — user never chose; avoid the TCC prompt
        }
        return explicit
    }

    private func wireIntegrations() {

        // What's playing changed (video started/stopped in a fullscreen
        // browser) → re-check the "video only" fullscreen rule.
        MusicManager.shared.$playback
            .map { $0?.bundleIdentifier }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyFullscreenState() }
            .store(in: &cancellables)

        // "Hide in fullscreen" toggled, or a notch closed while a fullscreen
        // app is up → re-apply. Cheap and idempotent, so run on every change.
        SettingsStore.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyFullscreenState() }
            .store(in: &cancellables)

        // Display-related settings → rebuild the notch panels. objectWillChange
        // fires in willSet, so hop a runloop before reading, and only rebuild on
        // an actual change (slider drags fire this constantly).
        // Open-size changes are handled inside each NotchController.
        var showsExternal = SettingsStore.shared.showOnExternalDisplays
        SettingsStore.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let current = SettingsStore.shared.showOnExternalDisplays
                if current != showsExternal {
                    showsExternal = current
                    self.rebuildControllers()
                }
                let showIcon = SettingsStore.shared.showMenuBarIcon
                if self.statusItem?.isVisible != showIcon { self.statusItem?.isVisible = showIcon }
            }
            .store(in: &cancellables)

        // Enabling the Bluetooth live activity at runtime boots the monitor
        // (start() is idempotent; the TCC prompt fires on first IOBluetooth use,
        // which is fine here because the user just flipped the toggle).
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                if Self.bluetoothExplicitlyWanted {
                    BluetoothMonitor.shared.start()
                } else {
                    BluetoothMonitor.shared.stop()
                }
            }
        }

        // ⌥⌘N hides / shows the whole island.
        toggleHotKey = GlobalHotKey(
            keyCode: UInt32(kVK_ANSI_N),
            modifiers: UInt32(cmdKey | optionKey)
        ) { [weak self] in
            self?.toggleHidden()
        }
        if toggleHotKey == nil {
            NSLog("Dallang: global hotkey ⌥⌘N registration failed (conflict with another app?)")
        }
    }

    // MARK: Controllers

    private func rebuildControllers() {
        let states = controllers.map { ($0.viewModel.geometry.screenFrame, $0.viewModel) }
        controllers.forEach { $0.tearDown() }
        controllers.removeAll()

        let settings = SettingsStore.shared
        var screens = NSScreen.screens
        if !settings.showOnExternalDisplays {
            screens = screens.filter { $0.safeAreaInsets.top > 0 }
        }
        if screens.isEmpty, let fallback = NSScreen.main ?? NSScreen.screens.first {
            screens = [fallback]
        }
        controllers = screens.map { screen in
            let controller = NotchController(screen: screen, settings: settings)
            controller.viewModel.onStateChange = { [weak self] state in
                if state == .closed {
                    // Let the close animation finish before withdrawing the panel.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        self?.applyFullscreenState()
                    }
                } else {
                    // Opened while hidden (e.g. an agent permission request) → show now.
                    self?.applyFullscreenState()
                }
            }
            if let previous = states.first(where: { $0.0 == screen.frame })?.1, previous.state == .open {
                controller.viewModel.open()
                controller.viewModel.isPinned = previous.isPinned
            }
            return controller
        }
        applyFullscreenState()
    }

    private func applyFullscreenState() {
        let mode = SettingsStore.shared.fullscreenHideMode
        let manual = manuallyHidden
        controllers.forEach { $0.applyFullscreenState(hideMode: mode, manuallyHidden: manual) }
        MediaKeyInterceptor.shared.notchHidden = !controllers.isEmpty && controllers.allSatisfy { $0.isSuppressed }
    }

    private func toggleHidden() {
        manuallyHidden.toggle()
        hideMenuItem?.title = manuallyHidden ? "노치 보이기" : "노치 숨기기"
        applyFullscreenState()
    }

    private func primaryController() -> NotchController? {
        controllerUnderMouse() ?? controllers.first
    }

    private func controllerUnderMouse() -> NotchController? {
        let mouse = NSEvent.mouseLocation
        return controllers.first { $0.viewModel.geometry.screenFrame.contains(mouse) } ?? controllers.first
    }

    // MARK: Status item & settings window

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(
            systemSymbolName: "sparkles.rectangle.stack",
            accessibilityDescription: "Dallang"
        )

        let menu = NSMenu()
        let toggleItem = NSMenuItem(title: "노치 열기/닫기", action: #selector(toggleNook), keyEquivalent: "")
        menu.addItem(toggleItem)
        let hideItem = NSMenuItem(title: "노치 숨기기", action: #selector(toggleHiddenFromMenu), keyEquivalent: "n")
        hideItem.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(hideItem)
        hideMenuItem = hideItem
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Dallang 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        if let quit = menu.items.last { quit.target = nil }
        item.menu = menu
        item.isVisible = SettingsStore.shared.showMenuBarIcon
        statusItem = item
    }

    @objc private func toggleHiddenFromMenu() {
        toggleHidden()
    }

    @objc private func toggleNook() {
        primaryController()?.viewModel.toggle()
    }

    /// The open notch would cover the window's upper part, so it closes first.
    @objc func openSettings() {
        controllers.forEach { $0.viewModel.close() }
        SettingsWindow.shared.show()
    }
}
