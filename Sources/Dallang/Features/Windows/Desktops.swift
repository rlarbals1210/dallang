import AppKit

/// What macOS doesn't say publicly about desktops ("spaces"): which one a
/// window is on, and how to go there. If the calls ever go away, windows on
/// other desktops are simply not listed.
enum Desktops {
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopyDesktops = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopyForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias CopyPictures = @convention(c) (Int32, UnsafeMutablePointer<CGWindowID>, UInt32, UInt32) -> Unmanaged<CFArray>?
    private typealias HiddenNotices = @convention(c) (Int32, CGWindowID, Bool, UnsafeMutableRawPointer) -> Int32
    private typealias CreateDesktop = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowDesktops = @convention(c) (Int32, CFArray) -> Int32
    private typealias MoveWindows = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32
    private typealias RemoveDesktop = @convention(c) (Int32, UInt64) -> Int32
    private typealias ProcessNumber = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32
    private typealias SetFront = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32) -> Int32

    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let connection = call("SLSMainConnectionID", as: Connection.self)
    private static let copyDesktops = call("SLSCopyManagedDisplaySpaces", as: CopyDesktops.self)
    private static let copyForWindows = call("SLSCopySpacesForWindows", as: CopyForWindows.self)
    private static let copyPictures = call("SLSHWCaptureWindowList", as: CopyPictures.self)
    private static let hiddenNotices = call("SLSPackagesEnableWindowOcclusionNotifications", as: HiddenNotices.self)
    private static let createDesktop = call("SLSSpaceCreate", as: CreateDesktop.self)
    private static let setLevel = call("SLSSpaceSetAbsoluteLevel", as: SetLevel.self)
    private static let showDesktops = call("SLSShowSpaces", as: ShowDesktops.self)
    private static let moveWindows = call("SLSSpaceAddWindowsAndRemoveFromSpaces", as: MoveWindows.self)
    private static let removeDesktop = call("SLSSpaceDestroy", as: RemoveDesktop.self)
    private static let setFront = call("_SLPSSetFrontProcessWithOptions", as: SetFront.self)
    private static let processNumber: ProcessNumber? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessForPID").map { unsafeBitCast($0, to: ProcessNumber.self) }

    private static func call<Call>(_ name: String, as type: Call.Type) -> Call? {
        guard let library, let symbol = dlsym(library, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    /// The desktops shown right now (one per display), and the ones that belong
    /// to a full-screen app.
    static func current() -> (visible: Set<Int>, fullScreen: Set<Int>) {
        guard let connection, let copyDesktops,
              let displays = copyDesktops(connection())?.takeRetainedValue() as? [[String: Any]] else { return ([], []) }
        return sorted(displays)
    }

    static func sorted(_ displays: [[String: Any]]) -> (visible: Set<Int>, fullScreen: Set<Int>) {
        func id(_ desktop: [String: Any]) -> Int? { (desktop["id64"] as? NSNumber)?.intValue }
        let all = displays.flatMap { $0["Spaces"] as? [[String: Any]] ?? [] }
        return (Set(displays.compactMap { ($0["Current Space"] as? [String: Any]).flatMap(id) }),
                Set(all.filter { ($0["type"] as? NSNumber)?.intValue == 4 }.compactMap(id)))
    }

    /// Empty for a window that is put away, such as a tab in the background.
    static func containing(_ window: CGWindowID) -> [Int] {
        guard let connection, let copyForWindows else { return [] }
        let everyKind: Int32 = 7
        let found = copyForWindows(connection(), everyKind, [NSNumber(value: window)] as CFArray)?.takeRetainedValue() as? [NSNumber]
        return found?.map(\.intValue) ?? []
    }

    static func isShown(_ window: CGWindowID) -> Bool { !current().visible.isDisjoint(with: containing(window)) }

    // MARK: Staying put

    /// Layers of Dallang's own, which stay where they are while desktops are
    /// swiped. macOS keeps its lock screen at 300.
    enum Layer: Int32 {
        case overDesktops = 100
        case overLockScreen = 400
    }

    @MainActor private static var layers: [Layer: UInt64] = [:]

    /// Takes one of Dallang's windows off the desktops and into a layer. Any
    /// `orderFront` puts it back on the desktop in use, so this is done again then.
    /// False if macOS doesn't offer it. What the calls answer means nothing:
    /// macOS 27 reports errors when they work.
    @MainActor
    static func holdStill(_ window: CGWindowID, in place: Layer = .overDesktops) -> Bool {
        guard let connection, let createDesktop, let setLevel, let showDesktops, let moveWindows else { return false }
        if layers[place] == nil {
            let new = createDesktop(connection(), 1, nil)
            guard new != 0 else { return false }
            _ = setLevel(connection(), new, place.rawValue)
            layers[place] = new
        }
        guard let layer = layers[place] else { return false }
        _ = showDesktops(connection(), [NSNumber(value: layer)] as CFArray)
        let everyKind: Int32 = 7
        _ = moveWindows(connection(), layer, [NSNumber(value: window)] as CFArray, everyKind)
        return true
    }

    @MainActor
    static func removeLayers() {
        guard let connection, let removeDesktop else { return }
        for layer in layers.values { _ = removeDesktop(connection(), layer) }
        layers = [:]
    }

    static func isOnScreen(_ window: CGWindowID) -> Bool {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.contains { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == window }
    }

    // MARK: Windows

    /// Whether an app hears that one of its windows can't be seen anymore. While
    /// it doesn't, a browser goes on drawing the video in it.
    static func setHiddenNotices(_ window: CGWindowID, _ on: Bool) -> Bool {
        guard let connection, let hiddenNotices else { return false }
        var before: Int64 = 0
        return hiddenNotices(connection(), window, on, &before) == 0
    }

    /// The window as it is, also when it is covered or on another desktop.
    /// `sharp`: every pixel of a Retina display.
    static func picture(of window: CGWindowID, sharp: Bool) -> CGImage? {
        guard let connection, let copyPictures else { return nil }
        var window = window
        let options: UInt32 = (sharp ? 1 << 8 : 1 << 9) | 1 << 11 // 11: also the parts off the screen
        guard let found = copyPictures(connection(), &window, 1, options)?.takeRetainedValue() as? [CGImage],
              let image = found.first, image.width > 1, image.height > 1 else { return nil }
        return image
    }

    /// Goes to the window's desktop with the window in front.
    static func show(_ window: CGWindowID, of pid: pid_t) -> Bool {
        guard let processNumber, let setFront else { return false }
        var process: (UInt32, UInt32) = (0, 0)
        return withUnsafeMutableBytes(of: &process) { bytes in
            guard let number = bytes.baseAddress, processNumber(pid, number) == 0 else { return false }
            let askedByUser: UInt32 = 0x200
            return setFront(number, window, askedByUser) == 0
        }
    }
}

/// One look at every app's windows on every desktop.
struct WindowScene: Sendable {
    /// Every window there is, also the ones not listed below.
    let numbers: Set<Int>

    struct Entry: Equatable, Sendable {
        let number: CGWindowID
        let pid: pid_t
        let frame: CGRect
        /// Empty without the screen recording permission.
        let title: String
    }

    private let entries: [Entry]
    var listed: [Entry] { entries }
    /// On the desktops shown now, front to back.
    let onScreen: [Entry]
    private let visible: Set<Int>
    private let fullScreen: Set<Int>

    static func now() -> WindowScene {
        // Only the list of what is on the screen is in order, front to back.
        let all = look([.optionAll, .excludeDesktopElements]), onScreen = look([.optionOnScreenOnly, .excludeDesktopElements])
        let desktops = Desktops.current()
        return WindowScene(numbers: Set(all.numbers), entries: all.entries, onScreen: onScreen.entries,
                           visible: desktops.visible, fullScreen: desktops.fullScreen)
    }

    private static func look(_ options: CGWindowListOption) -> (numbers: [Int], entries: [Entry]) {
        let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        let entries = info.compactMap { window -> Entry? in
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let number = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.width >= 80, frame.height >= 60 else { return nil }
            return Entry(number: number, pid: pid, frame: frame, title: window[kCGWindowName as String] as? String ?? "")
        }
        return (info.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue }, entries)
    }

    /// An app's windows on desktops not shown now, and whether each is full screen.
    func elsewhere(_ pid: pid_t, known: Set<CGWindowID>) -> [(Entry, Bool)] {
        guard !visible.isEmpty else { return [] }
        let found = entries.filter { $0.pid == pid && !known.contains($0.number) && $0.frame.width >= 200 && $0.frame.height >= 120 }
            .compactMap { entry -> (Entry, Int)? in
                let desktops = Desktops.containing(entry.number)
                guard let first = desktops.first, visible.isDisjoint(with: desktops) else { return nil }
                return (entry, first)
            }
        return Self.real(found, fullScreen: fullScreen).map { ($0.0, fullScreen.contains($0.1)) }
    }

    /// The full-screen windows on these desktops, and all of one app's.
    func windows(on desktops: Set<Int>, of pid: pid_t?) -> [Entry] {
        let found = entries.filter { $0.frame.width >= 200 && $0.frame.height >= 120 }.compactMap { entry -> (Entry, Int)? in
            Desktops.containing(entry.number).first(where: desktops.contains).map { (entry, $0) }
        }
        return Self.real(found, fullScreen: fullScreen).filter { fullScreen.contains($0.1) || $0.0.pid == pid }.map(\.0)
    }

    /// Apps keep helper windows next to the real ones: without a title, or,
    /// beside a full-screen window, its toolbar.
    static func real(_ found: [(Entry, Int)], fullScreen: Set<Int>) -> [(Entry, Int)] {
        func area(_ entry: Entry) -> CGFloat { entry.frame.width * entry.frame.height }
        let titled = found.filter { !$0.0.title.isEmpty }
        let likely = titled.isEmpty ? Array(found.sorted { area($0.0) > area($1.0) }.prefix(1)) : titled
        return likely.filter { entry, desktop in
            guard fullScreen.contains(desktop) else { return true }
            let largest = found.filter { $0.1 == desktop }.map { area($0.0) }.max() ?? 0
            return area(entry) >= largest * 0.3
        }
    }
}
