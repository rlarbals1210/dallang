import AppKit
import ApplicationServices
import SwiftUI

/// Short ways to read another app through Accessibility.
enum AX {
    static func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }

    static func string(_ element: AXUIElement, _ key: String) -> String? { value(element, key) as? String }
    static func bool(_ element: AXUIElement, _ key: String) -> Bool { value(element, key) as? Bool ?? false }
    static func elements(_ element: AXUIElement, _ key: String) -> [AXUIElement] { value(element, key) as? [AXUIElement] ?? [] }

    static func size(_ element: AXUIElement) -> CGSize? {
        var size = CGSize.zero
        guard let value = value(element, kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    /// In Accessibility's coordinates: from the top left of the first screen.
    static func frame(_ element: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero
        guard let size = size(element), let value = value(element, kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cgPoint, &origin) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}

/// A window of another app.
struct AppWindow: Identifiable, @unchecked Sendable {
    enum Place: Sendable { case here, minimized, otherDesktop, fullScreen }

    let id: Int
    /// Needed to take its picture.
    let number: CGWindowID?
    let title: String
    /// From the top left of the first screen.
    let frame: CGRect
    let place: Place
    /// Nil on other desktops: Accessibility doesn't see those windows.
    let element: AXUIElement?

    var size: CGSize { frame.size }
    var isMinimized: Bool { place == .minimized }

    /// Said on its picture when choosing it does more than bring it forward.
    var note: String? {
        switch place {
        case .here: return nil
        case .minimized: return "최소화됨"
        case .otherDesktop: return "다른 데스크탑"
        case .fullScreen: return "전체 화면"
        }
    }
}

/// Finds and raises other apps' windows. An app that hangs answers
/// late, so none of this belongs on the main thread.
enum AppWindows {
    private typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    /// Not public; without it there are titles but no pictures.
    private static let windowNumber: WindowNumber? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow").map { unsafeBitCast($0, to: WindowNumber.self) }

    /// Front to back, then the ones on other desktops. `patience`: how long an
    /// app may take to answer, in seconds.
    static func list(_ pid: pid_t, in scene: WindowScene, patience: Float = 0.5) -> [AppWindow] {
        let near = nearby(pid, patience: patience)
        let far = scene.elsewhere(pid, known: Set(near.compactMap(\.number))).map { entry, isFullScreen in
            AppWindow(id: Int(entry.number), number: entry.number, title: entry.title, frame: entry.frame,
                      place: isFullScreen ? .fullScreen : .otherDesktop, element: nil)
        }
        return near + far
    }

    /// The ones Accessibility knows: on this desktop, or minimized.
    private static func nearby(_ pid: pid_t, patience: Float) -> [AppWindow] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, patience)
        return AX.elements(app, kAXWindowsAttribute).enumerated().compactMap { index, element -> AppWindow? in
            AXUIElementSetMessagingTimeout(element, patience)
            let kind = AX.string(element, kAXSubroleAttribute)
            guard kind == kAXStandardWindowSubrole || kind == kAXDialogSubrole,
                  let frame = AX.frame(element), frame.width >= 80, frame.height >= 60 else { return nil }
            var number: CGWindowID = 0
            let known = windowNumber?(element, &number) == .success && number != 0
            return AppWindow(id: known ? Int(number) : -(Int(pid) * 100 + index), number: known ? number : nil,
                             title: AX.string(element, kAXTitleAttribute) ?? "", frame: frame,
                             place: AX.bool(element, kAXMinimizedAttribute) ? .minimized : .here, element: element)
        }
    }

    /// Brings one window to the front: out of the Dock, or from another desktop.
    static func raise(_ window: AppWindow, of app: NSRunningApplication) async {
        if app.isHidden { app.unhide() }
        if let element = window.element {
            raise(element, minimized: window.isMinimized)
            bringForward(app)
            return
        }
        guard let number = window.number else { return bringForward(app) }
        let pid = app.processIdentifier
        // First its app's front window, then what a click on the Dock icon does:
        // macOS moves to the desktop of the app's front window by itself.
        if let element = distant(number, of: pid) { raise(element, minimized: false) }
        await open(app)
        for _ in 0..<3 {
            try? await Task.sleep(for: .milliseconds(400))
            if Desktops.isShown(number) {
                if let element = nearby(pid, patience: 0.5).first(where: { $0.number == number })?.element { raise(element, minimized: false) }
                return
            }
            _ = Desktops.show(number, of: pid)
        }
    }

    private static func open(_ app: NSRunningApplication) async {
        guard let url = app.bundleURL else { return bringForward(app) }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    private typealias FromToken = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private static let fromToken: FromToken? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementCreateWithRemoteToken").map { unsafeBitCast($0, to: FromToken.self) }

    /// A window on another desktop. An app doesn't list those, but answers when
    /// asked for one by its running number, so the numbers are tried in turn.
    private static func distant(_ window: CGWindowID, of pid: pid_t) -> AXUIElement? {
        guard let fromToken, let windowNumber else { return nil }
        let started = Date()
        for id in UInt64(0)..<4_000 {
            if id % 50 == 0, Date().timeIntervalSince(started) > 0.3 { return nil }
            var token = Data()
            withUnsafeBytes(of: pid) { token.append(contentsOf: $0) }
            withUnsafeBytes(of: Int32(0)) { token.append(contentsOf: $0) }
            withUnsafeBytes(of: Int32(0x636f_636f)) { token.append(contentsOf: $0) }
            withUnsafeBytes(of: id) { token.append(contentsOf: $0) }
            guard let element = fromToken(token as CFData)?.takeRetainedValue() else { continue }
            var number: CGWindowID = 0
            // Its buttons give the same number.
            if windowNumber(element, &number) == .success, number == window,
               AX.string(element, kAXRoleAttribute) == kAXWindowRole { return element }
        }
        return nil
    }

    private static func raise(_ element: AXUIElement, minimized: Bool) {
        if minimized { AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }

    /// An app without a Dock icon, like this one, may not simply activate another.
    static func bringForward(_ app: NSRunningApplication) {
        if app.isHidden { app.unhide() }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier),
                                     kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        app.activate(options: [])
    }

    // MARK: Permissions

    static var canCapture: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks for what is missing, one at a time: macOS shows a window for each.
    @MainActor
    static func requestAccess() {
        if !AXIsProcessTrusted() {
            MediaKeyInterceptor.shared.requestPermission()
        } else if !canCapture {
            CGRequestScreenCaptureAccess()
        }
    }
}

/// Reacts to the first click, although Dallang is not the active app.
final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
