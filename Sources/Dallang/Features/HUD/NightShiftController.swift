import AppKit
import Combine
import Foundation

/// Night Shift on/off through CoreBrightness' CBBlueLightClient — the same
/// private API the Control Center toggle and apps like Night Owl use.
/// If a macOS update removes it, `isAvailable` turns false and toggling
/// does nothing (never crashes).
@MainActor
final class NightShiftController: ObservableObject {
    static let shared = NightShiftController()

    @Published private(set) var isEnabled = false

    private let client: NSObject?
    private typealias GetStatusFn = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool
    private typealias SetEnabledFn = @convention(c) (AnyObject, Selector, Bool) -> Bool
    private let getStatusSel = NSSelectorFromString("getBlueLightStatus:")
    private let setEnabledSel = NSSelectorFromString("setEnabled:")

    var isAvailable: Bool {
        guard let client else { return false }
        return client.responds(to: getStatusSel) && client.responds(to: setEnabledSel)
    }

    private init() {
        _ = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
        if let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type {
            client = type.init()
        } else {
            client = nil
        }
        refresh()
    }

    /// Status struct starts with BOOL active, BOOL enabled, … — read `enabled`.
    func refresh() {
        guard isAvailable, let client,
              let imp = client.method(for: getStatusSel) else { return }
        let fn = unsafeBitCast(imp, to: GetStatusFn.self)
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: 128, alignment: 8)
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: 128)
        guard fn(client, getStatusSel, buffer) else { return }
        let enabled = buffer.load(fromByteOffset: 1, as: UInt8.self) != 0
        if enabled != isEnabled { isEnabled = enabled }
    }

    func toggle() {
        guard isAvailable, let client, let imp = client.method(for: setEnabledSel) else { return }
        refresh()
        let fn = unsafeBitCast(imp, to: SetEnabledFn.self)
        if fn(client, setEnabledSel, !isEnabled) {
            isEnabled.toggle()
        }
    }
}
