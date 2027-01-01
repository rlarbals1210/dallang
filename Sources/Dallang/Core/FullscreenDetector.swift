import AppKit
import ColorSync

/// Detects which displays are currently showing a fullscreen app, so the notch
/// can get out of the way. Uses CGWindowList bounds + owner only (no window
/// titles), which needs no Screen Recording permission.
@MainActor
final class FullscreenDetector {
    static let shared = FullscreenDetector()

    /// Called whenever the set of fullscreen displays changes.
    var onChange: (() -> Void)?

    /// Display IDs that currently show a fullscreen app, also one of two side by side.
    private(set) var fullscreenDisplays: Set<CGDirectDisplayID> = []
    /// The app whose window covers the whole display, if one does.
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
                // Space switches animate; check now and until they settle.
                Task { @MainActor in
                    for wait in [0, 150, 300, 500] {
                        try? await Task.sleep(for: .milliseconds(wait))
                        FullscreenDetector.shared.evaluate()
                    }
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
        let (displays, owners) = Self.detect()
        guard owners != fullscreenOwners || displays != fullscreenDisplays else { return }
        fullscreenOwners = owners
        fullscreenDisplays = displays
        onChange?()
    }

    private static func detect() -> (displays: Set<CGDirectDisplayID>, owners: [CGDirectDisplayID: pid_t]) {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return ([], [:]) }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return ([], [:])
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier

        // Screen frames in CG (top-left origin) coordinates.
        let ownSpaces = fullscreenSpaces(in: managedSpaces())
        let targets: [(id: CGDirectDisplayID, frame: CGRect, ownSpace: Bool)] = screens.compactMap { screen in
            guard let id = displayID(of: screen) else { return nil }
            let f = screen.frame
            let cg = CGRect(x: f.minX, y: primary.frame.maxY - f.maxY, width: f.width, height: f.height)
            let ownSpace = ownSpaces.contains("Main") || ownSpaces.contains(uuid(of: id) ?? "")
            return (id, cg, ownSpace)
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
            for target in targets where result[target.id] == nil
                && Self.covers(bounds, target.frame, ownSpace: target.ownSpace) {
                result[target.id] = pid
            }
        }
        return (fullscreen(targets.map { ($0.id, $0.ownSpace) }, covered: result), result)
    }

    /// In a fullscreen space no window has to cover the display: two apps can
    /// share it, and some leave a strip free.
    static func fullscreen(_ displays: [(id: CGDirectDisplayID, ownSpace: Bool)],
                           covered: [CGDirectDisplayID: pid_t]) -> Set<CGDirectDisplayID> {
        Set(displays.filter(\.ownSpace).map(\.id)).union(covered.keys)
    }

    /// A window counts as fullscreen when it fills the whole display. Beside a
    /// real notch macOS starts it below the menu-bar strip, where an ordinary
    /// maximized window also starts: that only counts in a fullscreen space.
    static func covers(_ window: CGRect, _ screen: CGRect, ownSpace: Bool) -> Bool {
        let tolerance: CGFloat = 2
        guard abs(window.minX - screen.minX) <= tolerance,
              window.width >= screen.width - tolerance,
              window.maxY >= screen.maxY - tolerance else { return false }
        let gap = window.minY - screen.minY
        return abs(gap) <= tolerance || (ownSpace && gap > 0 && gap <= 60)
    }

    // MARK: Spaces

    /// Displays (as UUIDs; "Main" when all share one space) whose current space
    /// belongs to a fullscreen app.
    static func fullscreenSpaces(in displays: [[String: Any]]) -> Set<String> {
        Set(displays.compactMap { display in
            guard let space = display["Current Space"] as? [String: Any],
                  (space["type"] as? NSNumber)?.intValue == 4 else { return nil }
            return display["Display Identifier"] as? String
        })
    }

    private typealias Connection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    /// macOS has no public way to ask this. If the call ever goes away, only
    /// windows that fill the whole display are noticed, as before.
    private static let spacesCall: (connection: Connection, copy: CopySpaces)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(library, "SLSMainConnectionID"),
              let copy = dlsym(library, "SLSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: Connection.self), unsafeBitCast(copy, to: CopySpaces.self))
    }()

    private static func managedSpaces() -> [[String: Any]] {
        guard let call = spacesCall else { return [] }
        return call.copy(call.connection())?.takeRetainedValue() as? [[String: Any]] ?? []
    }

    private static func uuid(of display: CGDirectDisplayID) -> String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }
}
