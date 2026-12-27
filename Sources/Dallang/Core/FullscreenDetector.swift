import AppKit

/// Detects which displays are currently showing a fullscreen app, so the notch
/// can get out of the way. Uses CGWindowList bounds + owner only (no window
/// titles), which needs no Screen Recording permission.
@MainActor
final class FullscreenDetector {
    static let shared = FullscreenDetector()

    /// Called whenever the set of fullscreen displays changes.
    var onChange: (() -> Void)?

    /// Display IDs that currently show a window covering the whole screen.
    private(set) var fullscreenDisplays: Set<CGDirectDisplayID> = []
    /// Front-most fullscreen window owner per display.
    private(set) var fullscreenOwners: [CGDirectDisplayID: pid_t] = [:]

    /// Dedicated video players: fullscreen in these always counts as video.
    static let videoPlayerBundleIDs: Set<String> = [
        "com.apple.QuickTimePlayerX", "com.apple.TV", "com.colliderli.iina",
        "org.videolan.vlc", "io.mpv", "com.firecore.infuse", "com.netflix.Netflix",
    ]

    /// True when the fullscreen app on this display is playing video: a
    /// dedicated player, or the same app that currently owns "Now Playing"
    /// (e.g. YouTube in Chrome). Fullscreen VS Code while Spotify plays → false.
    func isShowingVideo(on screen: NSScreen) -> Bool {
        guard let id = Self.displayID(of: screen), let pid = fullscreenOwners[id],
              let app = NSRunningApplication(processIdentifier: pid),
              let bundle = app.bundleIdentifier else { return false }
        if Self.videoPlayerBundleIDs.contains(bundle) { return true }
        if let playing = MusicManager.shared.playback?.bundleIdentifier, playing == bundle { return true }
        return false
    }

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    private init() {}

    func start() {
        guard timer == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                // Space switches animate; check now and again once they settle.
                Task { @MainActor in
                    FullscreenDetector.shared.evaluate()
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    FullscreenDetector.shared.evaluate()
                }
            })
        }
        // Safety net for transitions that post no notification (e.g. a video
        // player entering fullscreen inside an already-active app).
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            MainActor.assumeIsolated { FullscreenDetector.shared.evaluate() }
        }
        t.tolerance = 0.3
        timer = t
        evaluate()
    }

    func isFullscreen(_ screen: NSScreen) -> Bool {
        guard let id = Self.displayID(of: screen) else { return false }
        return fullscreenDisplays.contains(id)
    }

    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }

    func evaluate() {
        let owners = Self.detect()
        guard owners != fullscreenOwners else { return }
        fullscreenOwners = owners
        fullscreenDisplays = Set(owners.keys)
        onChange?()
    }

    private static func detect() -> [CGDirectDisplayID: pid_t] {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return [:] }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier

        // Screen frames in CG (top-left origin) coordinates.
        let targets: [(CGDirectDisplayID, CGRect)] = screens.compactMap { screen in
            guard let id = displayID(of: screen) else { return nil }
            let f = screen.frame
            let cg = CGRect(x: f.minX, y: primary.frame.maxY - f.maxY, width: f.width, height: f.height)
            return (id, cg)
        }

        // CGWindowList is ordered front-to-back, so the first match per
        // display is the visible fullscreen window.
        var result: [CGDirectDisplayID: pid_t] = [:]
        for window in info {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? Int32, pid != ownPID,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { continue }
            for (id, frame) in targets where result[id] == nil && Self.covers(bounds, frame) {
                result[id] = pid
            }
        }
        return result
    }

    /// A window counts as fullscreen when it fills the whole display, menu-bar
    /// strip included (normal maximized windows stop below the menu bar).
    private static func covers(_ window: CGRect, _ screen: CGRect) -> Bool {
        let tolerance: CGFloat = 2
        return abs(window.minX - screen.minX) <= tolerance
            && abs(window.minY - screen.minY) <= tolerance
            && window.width >= screen.width - tolerance
            && window.height >= screen.height - tolerance
    }
}
