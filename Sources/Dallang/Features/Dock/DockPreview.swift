import AppKit
import ApplicationServices
import SwiftUI

/// Shows an app's windows while the pointer rests on its Dock icon. The Dock
/// itself says which icon that is, so nothing runs until the pointer is there.
/// Off until chosen in Settings → 기능.
@MainActor
final class DockPreview {
    static let shared = DockPreview()
    nonisolated static let enabledKey = "dock.preview"
    nonisolated static let heightKey = "dock.preview.height"
    nonisolated static let delayKey = "dock.preview.delay"
    nonisolated static let defaultHeight = 120
    nonisolated static let defaultDelay = 350 // ms

    private struct Shown {
        let app: NSRunningApplication
        let icon: CGRect
        let edge: DockPreviewLayout.Edge
        let content: DockPreviewContent
    }

    private var dockIcons: AXUIElement?
    private var observer: AXObserver?
    private var attaching: Task<Void, Never>?
    private var dockQuit: DispatchSourceProcess?
    private var clicks: Any?

    /// The app under the pointer, and the one just clicked: that one opens a
    /// window or a menu, so its preview stays away until the pointer moves on.
    private var hovered: URL?
    private var clicked: URL?
    private var loading: Task<Void, Never>?

    private var shown: Shown?
    private var panel: NSPanel?
    private var host: FirstClickView<DockPreviewView>?
    private var watch: Timer?
    private var leftAt: Date?

    private init() {}

    /// Follows the switch in the settings.
    func sync() {
        UserDefaults.standard.bool(forKey: Self.enabledKey) ? start() : stop()
        WindowPictures.shared.sync()
    }

    // MARK: Listening to the Dock

    private func start() {
        guard attaching == nil, dockIcons == nil else { return }
        attaching = Task { [weak self] in
            // Waits for the permission, and for the Dock when it restarts.
            while !Task.isCancelled, let self, !self.attach() {
                try? await Task.sleep(for: .seconds(2))
            }
            self?.attaching = nil
        }
    }

    private func stop() {
        attaching?.cancel()
        attaching = nil
        detach()
        panel = nil
        host = nil
    }

    private func attach() -> Bool {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return false }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let icons = AX.elements(app, kAXChildrenAttribute).first(where: { AX.string($0, kAXRoleAttribute) == kAXListRole }) else { return false }
        var observer: AXObserver?
        let changed: AXObserverCallback = { _, _, _, _ in
            MainActor.assumeIsolated { DockPreview.shared.pointerMoved() }
        }
        guard AXObserverCreate(dock.processIdentifier, changed, &observer) == .success, let observer,
              AXObserverAddNotification(observer, icons, kAXSelectedChildrenChangedNotification as CFString, nil) == .success else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = observer
        dockIcons = icons
        let quit = DispatchSource.makeProcessSource(identifier: dock.processIdentifier, eventMask: .exit, queue: .main)
        quit.setEventHandler {
            MainActor.assumeIsolated {
                DockPreview.shared.detach()
                DockPreview.shared.sync()
            }
        }
        quit.activate()
        dockQuit = quit
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in
            MainActor.assumeIsolated { DockPreview.shared.clickedElsewhere() }
        }
        return true
    }

    private func detach() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        if let clicks { NSEvent.removeMonitor(clicks) }
        observer = nil
        dockIcons = nil
        dockQuit?.cancel()
        dockQuit = nil
        clicks = nil
        hovered = nil
        clicked = nil
        loading?.cancel()
        hide()
    }

    private func pointerMoved() {
        guard let dockIcons else { return }
        guard let item = AX.elements(dockIcons, kAXSelectedChildrenAttribute).first else {
            // Off the icons, perhaps on the way to the preview: `watch` decides,
            // and the pictures keep coming.
            hovered = nil
            clicked = nil
            if shown == nil { loading?.cancel() }
            return
        }
        guard AX.string(item, kAXSubroleAttribute) == "AXApplicationDockItem", let url = AX.value(item, kAXURLAttribute) as? URL,
              let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == url.path }) else {
            hovered = nil
            clicked = nil
            loading?.cancel()
            hide()
            return
        }
        guard url != clicked, url != hovered else { return }
        clicked = nil
        hovered = url
        load(app, url, item)
    }

    private func clickedElsewhere() {
        clicked = hovered
        loading?.cancel()
        hide()
    }

    // MARK: Showing

    private func load(_ app: NSRunningApplication, _ url: URL, _ item: AXUIElement) {
        loading?.cancel()
        // Already looking around: the next one comes at once.
        let saved = UserDefaults.standard.object(forKey: Self.delayKey) as? Int ?? Self.defaultDelay
        let delay = shown == nil ? saved : 60
        let pid = app.processIdentifier
        loading = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            let (scene, windows) = await Task.detached(priority: .userInitiated) { () -> (WindowScene, [AppWindow]) in
                let scene = WindowScene.now()
                return (scene, AppWindows.list(pid, in: scene))
            }.value
            guard let self, !Task.isCancelled, self.hovered == url else { return }
            guard !windows.isEmpty, let height = self.show(app, windows, item) else { return self.hide() }
            let pictures = WindowPictures.shared
            pictures.forget(allBut: scene.numbers)
            let shown = windows.prefix(DockPreviewLayout.mostWindows).map { ($0, height) }
            await pictures.take(shown)
            guard !Task.isCancelled, self.shown?.app == app else { return }
            LiveWindows.shared.start { Array(shown.prefix(4)) }
        }
    }

    /// Nil when the icon can't be found; otherwise how tall the pictures are.
    private func show(_ app: NSRunningApplication, _ windows: [AppWindow], _ item: AXUIElement) -> CGFloat? {
        guard let dockIcons, let first = NSScreen.screens.first, let iconFrame = AX.frame(item), let dockFrame = AX.frame(dockIcons) else { return nil }
        let icon = DockPreviewLayout.flipped(iconFrame, screenHeight: first.frame.height)
        let dock = DockPreviewLayout.flipped(dockFrame, screenHeight: first.frame.height)
        let screen = (NSScreen.screens.first { $0.frame.intersects(icon) } ?? first).frame
        let edge = DockPreviewLayout.edge(dock: dock, screen: screen)
        let height = CGFloat(UserDefaults.standard.object(forKey: Self.heightKey) as? Int ?? Self.defaultHeight)

        let listed = Array(windows.prefix(DockPreviewLayout.mostWindows))
        let name = app.localizedName ?? ""
        let tiles = listed.map {
            DockPreviewContent.Tile(window: $0, size: DockPreviewLayout.tile($0.size, height: height), title: $0.title.isEmpty ? name : $0.title)
        }
        // 14: a tile's own margins and the space to the next; 60: the preview's and the screen's.
        let rows = DockPreviewLayout.rows(tiles.map(\.size.width), spacing: 14, limit: screen.width - 60 - (edge == .bottom ? 0 : dock.width))
        let content = DockPreviewContent(name: name, icon: app.icon, rows: rows.map { $0.map { tiles[$0] } },
                                         more: windows.count - listed.count, needsAccess: !AppWindows.canCapture)
        let appearing = shown == nil
        shown = Shown(app: app, icon: icon, edge: edge, content: content)
        present(on: screen, appearing: appearing)
        return height
    }

    private func view(_ content: DockPreviewContent) -> DockPreviewView {
        DockPreviewView(content: content) { [weak self] in self?.choose($0) } allow: { [weak self] in
            self?.hide()
            AppWindows.requestAccess()
        }
    }

    private func present(on screen: CGRect, appearing: Bool) {
        guard let shown else { return }
        let panel = self.panel ?? makePanel(shown.content)
        guard let host else { return }
        let light = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        panel.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        host.rootView = view(shown.content)
        host.layoutSubtreeIfNeeded()
        panel.setFrame(DockPreviewLayout.frame(host.fittingSize, icon: shown.icon, edge: shown.edge, screen: screen), display: true)
        panel.invalidateShadow()
        if appearing { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = SettingsMotion.reduced ? 0 : 0.14
            panel.animator().alphaValue = 1
        }
        leftAt = nil
        guard watch == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated { DockPreview.shared.checkPointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    private func makePanel(_ content: DockPreviewContent) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        // Above the Dock, whose own label it covers.
        panel.level = .popUpMenu
        let host = FirstClickView(rootView: view(content))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        self.host = host
        self.panel = panel
        return panel
    }

    /// The pointer may leave through places that belong to no one, such as the
    /// gap between the icon and the preview.
    private func checkPointer() {
        guard let shown, let panel else { return }
        if DockPreviewLayout.keeps(NSEvent.mouseLocation, panel: panel.frame, icon: shown.icon, edge: shown.edge) {
            leftAt = nil
        } else if let leftAt {
            if Date().timeIntervalSince(leftAt) > 0.25 { hide() }
        } else {
            leftAt = Date()
        }
    }

    private func hide() {
        watch?.invalidate()
        watch = nil
        leftAt = nil
        guard shown != nil else { return }
        loading?.cancel()
        LiveWindows.shared.stop()
        shown = nil
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = SettingsMotion.reduced ? 0 : 0.12
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                if DockPreview.shared.shown == nil { panel.orderOut(nil) }
            }
        }
    }

    private func choose(_ window: AppWindow) {
        guard let app = shown?.app else { return }
        loading?.cancel()
        hide()
        Task.detached(priority: .userInitiated) { await AppWindows.raise(window, of: app) }
    }
}
