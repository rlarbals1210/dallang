import AppKit
import Combine
import SwiftUI

/// Borderless, non-activating panel that floats over the notch on every space,
/// including over fullscreen apps. The window frame is always the full open
/// size, pinned top-center; all open/close morphing happens inside SwiftUI.
/// The frame is much larger than the visible notch, so the panel ignores
/// mouse events unless the pointer is over the notch itself (see
/// `updateMousePassThrough`); transparent-pixel click-through alone is not
/// reliable and used to swallow clicks/scrolls in apps underneath.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Never clamp to the visible frame — the whole point is to sit over the
    /// menu bar / notch area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class NotchController: NSObject {
    let panel: NotchPanel
    let viewModel: NotchViewModel
    private let screen: NSScreen
    private var clickOutsideMonitor: Any?
    private var settingsCancellable: AnyCancellable?
    private var heightCancellable: AnyCancellable?
    private var appearanceCancellable: AnyCancellable?
    private var mouseMonitors: [Any] = []
    private var stateCancellable: AnyCancellable?
    private var stillCancellables: Set<AnyCancellable> = []
    private var stillCheck: Task<Void, Never>?
    /// Nil until it is known whether holding the notch still works here.
    private var staysStill: Bool?

    /// Margin around the open content so shadows aren't clipped.
    private let framePadding: CGFloat = 60

    init(screen: NSScreen, settings: SettingsStore) {
        self.screen = screen
        let geometry = NotchGeometry.forScreen(screen)
        self.viewModel = NotchViewModel(geometry: geometry, settings: settings)

        panel = NotchPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel, .utilityWindow, .hudWindow],
            backing: .buffered,
            defer: true
        )
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.acceptsMouseMovedEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        updateAppearance()
        // Set AFTER isFloatingPanel — the isFloatingPanel setter resets level to .floating.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)

        let hosting = NSHostingView(
            rootView: NotchRootView()
                .environmentObject(viewModel)
                .environmentObject(settings)
        )
        hosting.wantsLayer = true
        panel.contentView = hosting

        applyFrame()
        panel.orderFrontRegardless()

        // Only hit testing follows content changes. Resizing the panel lags a SwiftUI layout pass.
        settingsCancellable = settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateAppearance()
                self?.updateMousePassThrough()
            }
        appearanceCancellable = NSApp.publisher(for: \.effectiveAppearance)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateAppearance() }
        heightCancellable = viewModel.$fittedOpenHeight.removeDuplicates().map { _ in () }
            .merge(with: viewModel.$providerCount.removeDuplicates().map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateMousePassThrough() }

        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            let point = NSEvent.mouseLocation
            Task { @MainActor [weak self] in
                guard let self, self.viewModel.state == .open, !self.viewModel.isPinned else { return }
                // The window is taller than the notch (transparent below it),
                // so test against the notch itself.
                if !NotchViewModel.acceptsPointer(point, in: self.viewModel.openNotchScreenRect, open: true) {
                    self.viewModel.close()
                }
            }
        }

        // Only the notch itself takes the mouse; everywhere else in the
        // (large, transparent) frame, clicks and scrolls go to the app below.
        startPassThroughTracking()
        stateCancellable = viewModel.$state.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateMousePassThrough() }
        updateMousePassThrough()
        followDesktops()
    }

    deinit {
        stillCheck?.cancel()
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
        }
        for monitor in mouseMonitors {
            NSEvent.removeMonitor(monitor)
        }
    }

    /// Glass follows light and dark mode; the other backgrounds are black in
    /// both. Said outright, because a panel like this one is dark by itself.
    private func updateAppearance() {
        let light = viewModel.settings.isWidgetStyle && NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        let name: NSAppearance.Name = light ? .aqua : .darkAqua
        if panel.appearance?.name != name { panel.appearance = NSAppearance(named: name) }
    }

    // MARK: Staying put while desktops are swiped

    /// Joining every desktop keeps the notch on each of them, but they still
    /// take it along when swiped; `.stationary` only concerns Mission Control.
    private func followDesktops() {
        let workspace = NSWorkspace.shared.notificationCenter
        let moments: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.activeSpaceDidChangeNotification),
            (workspace, NSWorkspace.screensDidWakeNotification),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification),
            // Locking can put the window back on a desktop.
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked")),
        ]
        for (center, name) in moments {
            center.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.holdStill() }
                .store(in: &stillCancellables)
        }
        DispatchQueue.main.async { [weak self] in self?.holdStill() }
    }

    private func holdStill() {
        guard staysStill != false, panel.isVisible, panel.windowNumber > 0 else { return }
        let window = CGWindowID(panel.windowNumber)
        guard Desktops.holdStill(window) else {
            staysStill = false
            return
        }
        stillCheck?.cancel()
        stillCheck = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            // Faded out over a fullscreen app there is nothing to look for.
            guard let self, self.panel.isVisible, !self.isSuppressed else { return }
            if Desktops.isOnScreen(window) {
                self.staysStill = true
                return
            }
            // A notch that moves is better than none: back to every desktop.
            // If it has worked before (the screen may just be locked), the next
            // change tries again.
            if self.staysStill == nil { self.staysStill = false }
            let behavior = self.panel.collectionBehavior
            self.panel.collectionBehavior = []
            self.panel.collectionBehavior = behavior
            self.panel.orderFrontRegardless()
        }
    }

    func refreshGeometry() {
        viewModel.geometry = NotchGeometry.forScreen(screen)
        applyFrame()
    }

    func tearDown() {
        let id = ObjectIdentifier(viewModel)
        AgentUsageManager.shared.setPanelVisible(false, panel: id)
        NotchAlertCoordinator.shared.setClosed(id, false)
        NotchAlertCoordinator.shared.setOpen(id, false)
        NotchAlertCoordinator.shared.setSuppressed(id, false)
        stillCancellables = []
        stillCheck?.cancel()
        panel.orderOut(nil)
    }

    /// Whether the panel is currently withdrawn because a fullscreen app
    /// covers this display.
    private(set) var isSuppressed = false
    private var shownAlpha: CGFloat = 1

    /// Hide the notch while a fullscreen app covers this display (when the
    /// setting is on). An open notch — e.g. one popped by an agent permission
    /// request — stays up until it closes, then gets hidden on the next check.
    func applyFullscreenState(hideMode: String, manuallyHidden: Bool = false) {
        if manuallyHidden, viewModel.state == .open {
            viewModel.isPinned = false
            viewModel.close()
        }
        let detector = FullscreenDetector.shared
        let fullscreenHide: Bool
        switch hideMode {
        case "always": fullscreenHide = detector.isFullscreen(screen)
        case "video": fullscreenHide = detector.isFullscreen(screen) && detector.isShowingVideo(on: screen)
        default: fullscreenHide = false
        }
        let shouldHide = manuallyHidden || (fullscreenHide && viewModel.state != .open)
        if isSuppressed != shouldHide {
            NotchAlertCoordinator.shared.setSuppressed(ObjectIdentifier(viewModel), shouldHide)
            isSuppressed = shouldHide
        }
        setHidden(shouldHide)
    }

    /// Hide by fading out and letting clicks through — never by ordering the
    /// panel out. Re-ordering a canJoinAllSpaces panel in during a Space
    /// switch can pin it to that one desktop, leaving the others without a notch.
    private func setHidden(_ hidden: Bool) {
        if hidden {
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        } else {
            updateMousePassThrough()
        }
        let alpha: CGFloat = hidden ? 0 : 1
        if shownAlpha != alpha {
            shownAlpha = alpha
            // It no longer leaves with the desktop, so it shouldn't just vanish.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SettingsMotion.reduced ? 0 : 0.15
                panel.animator().alphaValue = alpha
            }
        }
        if !hidden, !panel.isVisible {
            panel.orderFrontRegardless()
            holdStill()
        }
    }

    // MARK: Mouse pass-through

    private func startPassThroughTracking() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        // Pointer over other apps (panel currently ignoring the mouse).
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            Task { @MainActor [weak self] in self?.updateMousePassThrough() }
        }) {
            mouseMonitors.append(global)
        }
        // Pointer over our own panel (panel currently taking the mouse).
        let cancelHint: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
                                                  .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask.union(cancelHint), handler: { [weak self] event in
            if event.type != .mouseMoved { self?.viewModel.hints.dismiss() }
            Task { @MainActor [weak self] in self?.updateMousePassThrough() }
            return event
        }) {
            mouseMonitors.append(local)
        }
    }

    /// Closed notch (hardware cutout + live-activity wings) in screen
    /// coordinates, matching the offset NotchRootView applies to it.
    private var closedNotchScreenRect: CGRect {
        let screen = viewModel.geometry.screenFrame
        let size = viewModel.closedSize
        let dx = (viewModel.rightWingWidth - viewModel.leftWingWidth) / 2
        return CGRect(x: screen.midX - size.width / 2 + dx, y: screen.maxY - size.height,
                      width: size.width, height: size.height)
    }

    /// Take the mouse only while the pointer is over the visible notch.
    private func updateMousePassThrough() {
        guard !isSuppressed else { return } // hidden: setHidden keeps it ignoring
        let rect = viewModel.state == .open ? viewModel.openNotchScreenRect : closedNotchScreenRect
        let ignore = !NotchViewModel.acceptsPointer(NSEvent.mouseLocation, in: rect, open: viewModel.state == .open)
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
    }

    private func applyFrame() {
        let geometry = viewModel.geometry
        let size = NotchWidth.panelSize(screen: geometry.screenFrame.size,
                                        maxHeight: viewModel.maxOpenHeight, padding: framePadding)
        let frame = CGRect(
            x: geometry.screenFrame.midX - size.width / 2,
            y: geometry.screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        updateMousePassThrough()
    }
}
