import AppKit

/// What the keys mean. Kept apart from the listening so it can be tested.
struct SwitcherKeyState {
    enum Kind { case down, up, modifiers }
    enum Action: Equatable { case step(Int), row(down: Bool), finish, cancel }

    private(set) var isActive = false

    /// `swallow`: the key goes nowhere else.
    mutating func handle(_ kind: Kind, key: Int64, command: Bool, shift: Bool, other: Bool) -> (swallow: Bool, action: Action?) {
        switch kind {
        case .modifiers:
            guard isActive, !command else { return (false, nil) }
            isActive = false
            return (false, .finish)
        case .up:
            return (isActive, nil)
        case .down:
            if key == 48, command, !other {
                isActive = true
                return (true, .step(shift ? -1 : 1))
            }
            guard isActive else { return (false, nil) }
            switch key {
            case 123: return (true, .step(-1))
            case 124: return (true, .step(1))
            case 125: return (true, .row(down: true))
            case 126: return (true, .row(down: false))
            case 53:
                isActive = false
                return (true, .cancel)
            case 36, 76:
                isActive = false
                return (true, .finish)
            default:
                return (true, nil) // ⌘W or ⌘Q must not reach the app behind
            }
        }
    }

    mutating func end() { isActive = false }
}

/// Listens for ⌘Tab before macOS does. Every key press passes through here, so
/// it has its own thread, only looks at the key's number, and keeps nothing.
/// While a password is typed macOS hides the keys and shows its own switcher.
final class SwitcherKeys: @unchecked Sendable {
    private let lock = NSLock()
    private var state = SwitcherKeyState()
    private var tap: CFMachPort?
    private var loop: CFRunLoop?
    private let act: @Sendable (SwitcherKeyState.Action) -> Void

    init(act: @escaping @Sendable (SwitcherKeyState.Action) -> Void) { self.act = act }

    /// False without the Accessibility permission.
    func start() -> Bool {
        let events: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        let mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: switcherKeyCallback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0), .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Dallang.switcher"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let loop { CFRunLoopStop(loop) }
        tap = nil
        loop = nil
        end()
    }

    /// Closed by the mouse, or the release of ⌘ went unnoticed.
    func end() {
        lock.lock()
        state.end()
        lock.unlock()
    }

    /// True when the event goes no further.
    fileprivate func received(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let kind: SwitcherKeyState.Kind
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .keyDown: kind = .down
        case .keyUp: kind = .up
        case .flagsChanged: kind = .modifiers
        default: return false
        }
        let flags = event.flags
        lock.lock()
        let result = state.handle(kind, key: event.getIntegerValueField(.keyboardEventKeycode), command: flags.contains(.maskCommand),
                                  shift: flags.contains(.maskShift), other: flags.contains(.maskControl) || flags.contains(.maskAlternate))
        lock.unlock()
        if let action = result.action { act(action) }
        return result.swallow
    }
}

private func switcherKeyCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent,
                                 _ info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let info else { return Unmanaged.passUnretained(event) }
    let keys = Unmanaged<SwitcherKeys>.fromOpaque(info).takeUnretainedValue()
    return keys.received(type, event) ? nil : Unmanaged.passUnretained(event)
}
