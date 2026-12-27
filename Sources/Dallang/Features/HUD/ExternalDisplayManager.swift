// The display manager keeps the handles alive. All DDC I/O runs on its serial queue.
private struct DDCHandle: @unchecked Sendable {
    let raw: OpaquePointer
}

import AppKit
import Combine
import IOKit

// MARK: - DDC/CI over IOAVService (Apple Silicon)

/// Minimal DDC/CI brightness (VCP 0x10) access through the private IOAVService
/// API, loaded with dlopen/dlsym like DisplayServices. Only displays wired to
/// the Mac's own display pipeline (USB-C/Thunderbolt/HDMI) expose a
/// DCPAVServiceProxy — DisplayLink screens are virtual and never do.
private enum DDC {
    typealias CreateFn = @convention(c) (CFAllocator?, io_service_t) -> OpaquePointer?
    typealias I2CFn = @convention(c) (OpaquePointer, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
    static let create: CreateFn? = symbol("IOAVServiceCreateWithService")
    static let readI2C: I2CFn? = symbol("IOAVServiceReadI2C")
    static let writeI2C: I2CFn? = symbol("IOAVServiceWriteI2C")

    private static func symbol<T>(_ name: String) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    static var isAvailable: Bool { create != nil && readI2C != nil && writeI2C != nil }

    private static let chipAddress: UInt32 = 0x37
    private static let dataAddress: UInt32 = 0x51
    private static let brightnessCode: UInt8 = 0x10

    private static func checksum(_ initial: UInt8, _ bytes: ArraySlice<UInt8>) -> UInt8 {
        bytes.reduce(initial, ^)
    }

    /// Set VCP 0x10. Sent twice — some monitors drop the first write.
    static func setBrightness(_ service: OpaquePointer, raw: UInt16) -> Bool {
        guard let writeI2C else { return false }
        var packet: [UInt8] = [0x84, 0x03, brightnessCode, UInt8(raw >> 8), UInt8(raw & 0xFF), 0]
        packet[5] = checksum(0x6E ^ 0x51, packet[0..<5])
        var ok = false
        for _ in 0..<2 {
            usleep(10_000)
            if writeI2C(service, chipAddress, dataAddress, &packet, UInt32(packet.count)) == KERN_SUCCESS {
                ok = true
            }
        }
        return ok
    }

    /// Get VCP 0x10 → (current, max), or nil when the monitor doesn't answer.
    static func readBrightness(_ service: OpaquePointer) -> (current: UInt16, max: UInt16)? {
        guard let writeI2C, let readI2C else { return nil }
        for attempt in 0..<4 {
            var request: [UInt8] = [0x82, 0x01, brightnessCode, 0]
            request[3] = checksum(0x6E, request[0..<3])
            guard writeI2C(service, chipAddress, dataAddress, &request, UInt32(request.count)) == KERN_SUCCESS else {
                usleep(20_000)
                continue
            }
            usleep(50_000)
            // Reply: [src, len, 0x02, result, vcp, type, maxH, maxL, curH, curL, chk]
            var reply = [UInt8](repeating: 0, count: 11)
            let offset: UInt32 = attempt % 2 == 0 ? 0 : dataAddress
            guard readI2C(service, chipAddress, offset, &reply, UInt32(reply.count)) == KERN_SUCCESS else {
                usleep(20_000)
                continue
            }
            if reply[2] == 0x02, reply[3] == 0x00, reply[4] == brightnessCode {
                let max = UInt16(reply[6]) << 8 | UInt16(reply[7])
                let current = UInt16(reply[8]) << 8 | UInt16(reply[9])
                if max > 0, current <= max { return (current, max) }
            }
            usleep(20_000)
        }
        return nil
    }

    struct ServiceEntry {
        let service: OpaquePointer
        let productID: Int?
        let serial: Int?
        let vendor: Int?
        let name: String?
    }

    /// Walks the IORegistry: each framebuffer (AppleCLCD2 / IOMobileFramebufferShim)
    /// carries the display's EDID attributes and is followed by its
    /// DCPAVServiceProxy. Only "External" proxies are kept.
    static func externalServices() -> [ServiceEntry] {
        guard let create else { return [] }
        var iterator = io_iterator_t()
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != 0 else { return [] }
        defer { IOObjectRelease(root) }
        guard IORegistryEntryCreateIterator(root, kIOServicePlane,
                                            IOOptionBits(kIORegistryIterateRecursively),
                                            &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var result: [ServiceEntry] = []
        var attributes: [String: Any]?
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            let name = registryName(entry)
            if name == "AppleCLCD2" || name == "IOMobileFramebufferShim" {
                let display = property(entry, "DisplayAttributes") as? [String: Any]
                attributes = display?["ProductAttributes"] as? [String: Any]
            } else if name == "DCPAVServiceProxy" {
                if (property(entry, "Location") as? String) == "External",
                   let service = create(kCFAllocatorDefault, entry) {
                    result.append(ServiceEntry(
                        service: service,
                        productID: attributes?["ProductID"] as? Int,
                        serial: attributes?["SerialNumber"] as? Int,
                        vendor: attributes?["LegacyManufacturerID"] as? Int,
                        name: attributes?["ProductName"] as? String
                    ))
                }
                attributes = nil
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return result
    }

    private static func registryName(_ entry: io_registry_entry_t) -> String {
        var buffer = [CChar](repeating: 0, count: 128)
        guard IORegistryEntryGetName(entry, &buffer) == KERN_SUCCESS else { return "" }
        return String(cString: buffer)
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
    }
}

// MARK: - Manager

struct ExternalDisplay: Identifiable, Equatable {
    enum Kind: Equatable {
        /// Wired directly — brightness over DDC/CI.
        case ddc
        /// Driven by DisplayLink (virtual display) — hand off to its manager app.
        case displayLink
        /// Wired directly but no DDC path (hub, monitor setting off, …).
        case unsupported
    }

    let id: CGDirectDisplayID
    let name: String
    let kind: Kind
}

/// Lists external displays and controls their brightness over DDC/CI, falling
/// back to a DisplayLink Manager shortcut for DisplayLink-driven screens.
@MainActor
final class ExternalDisplayManager: ObservableObject {
    static let shared = ExternalDisplayManager()

    @Published private(set) var displays: [ExternalDisplay] = []
    /// 0...1 per display (last known; DDC reads are slow and sometimes fail).
    @Published private(set) var brightness: [CGDirectDisplayID: Double] = [:]

    private var services: [CGDirectDisplayID: OpaquePointer] = [:]
    private var maxValues: [CGDirectDisplayID: UInt16] = [:]
    private var pending: [CGDirectDisplayID: Double] = [:]
    private var inFlight: Set<CGDirectDisplayID> = []
    private let queue = DispatchQueue(label: "dallang.ddc", qos: .userInitiated)
    private var started = false
    /// Software dimming overlays for screens without a DDC path.
    private var dimWindows: [CGDirectDisplayID: NSWindow] = [:]
    /// Coalesced BetterDisplay requests (latest value per display).
    private var betterDisplayPending: [CGDirectDisplayID: Double] = [:]
    private var betterDisplayTimer: Timer?

    /// BetterDisplay can drive DisplayLink screens over DDC (experimental
    /// option in its display settings) — when it runs, hand brightness to it.
    /// Cached: refreshed on rescan and when BetterDisplay launches/quits
    /// (enumerating running apps on every render was costly).
    private(set) var betterDisplayRunning = false

    nonisolated private static func isBetterDisplay(_ app: NSRunningApplication?) -> Bool {
        (app?.bundleIdentifier ?? "").lowercased().contains("betterdisplay")
    }

    private func updateBetterDisplayRunning() {
        let running = NSWorkspace.shared.runningApplications.contains { Self.isBetterDisplay($0) }
        if running != betterDisplayRunning {
            betterDisplayRunning = running
            objectWillChange.send()
        }
    }

    /// How a display's slider is applied (for the caption).
    func method(for display: ExternalDisplay) -> String? {
        switch display.kind {
        case .ddc: return nil
        default: return betterDisplayRunning ? "BetterDisplay" : nil
        }
    }

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { ExternalDisplayManager.shared.rescan() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard Self.isDisplayLink(app) || Self.isBetterDisplay(app) else { return }
                MainActor.assumeIsolated { ExternalDisplayManager.shared.rescan() }
            }
        }
        rescan()
    }

    var displayLinkApp: NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { Self.isDisplayLink($0) }
    }

    nonisolated private static func isDisplayLink(_ app: NSRunningApplication?) -> Bool {
        (app?.bundleIdentifier ?? "").lowercased().contains("displaylink")
    }

    func openDisplayLinkManager() {
        guard let url = displayLinkApp?.bundleURL else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    func rescan() {
        updateBetterDisplayRunning()
        guard DDC.isAvailable else {
            apply([])
            return
        }
        queue.async {
            let entries = DDC.externalServices()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { ExternalDisplayManager.shared.apply(entries) }
            }
        }
    }

    private func apply(_ entries: [DDC.ServiceEntry]) {
        let externals: [(id: CGDirectDisplayID, name: String)] = NSScreen.screens.compactMap { screen in
            guard let id = FullscreenDetector.displayID(of: screen), CGDisplayIsBuiltin(id) == 0 else { return nil }
            return (id, screen.localizedName)
        }

        // Pair each AV service with the display whose EDID attributes match best.
        var matched: [CGDirectDisplayID: OpaquePointer] = [:]
        var unclaimed = externals.map(\.id)
        for entry in entries {
            var best: (id: CGDirectDisplayID, score: Int)?
            for id in unclaimed {
                let name = externals.first { $0.id == id }?.name
                var score = 0
                if let product = entry.productID, product == Int(CGDisplayModelNumber(id)) { score += 2 }
                if let serial = entry.serial, serial != 0, serial == Int(CGDisplaySerialNumber(id)) { score += 2 }
                if let vendor = entry.vendor, vendor == Int(CGDisplayVendorNumber(id)) { score += 1 }
                if let entryName = entry.name, entryName == name { score += 1 }
                if score > (best?.score ?? 0) { best = (id, score) }
            }
            if let best, best.score >= 2 {
                matched[best.id] = entry.service
                unclaimed.removeAll { $0 == best.id }
            } else if entries.count == 1, unclaimed.count == 1, let only = unclaimed.first {
                matched[only] = entry.service
                unclaimed.removeAll()
            }
        }

        let displayLinkRunning = displayLinkApp != nil
        services = matched
        // Drop overlays for screens that went away.
        for (id, window) in dimWindows where !externals.contains(where: { $0.id == id }) {
            window.orderOut(nil)
            dimWindows[id] = nil
        }
        // Screens without DDC: restore the saved level (software or BetterDisplay).
        for display in externals where matched[display.id] == nil {
            let saved = UserDefaults.standard.object(forKey: Self.defaultsKey(display.id)) as? Double ?? 1
            brightness[display.id] = saved
            if !betterDisplayRunning { softwareDim(display.id, saved) }
        }
        displays = externals.map { display in
            let kind: ExternalDisplay.Kind
            if matched[display.id] != nil {
                kind = .ddc
            } else if displayLinkRunning {
                kind = .displayLink
            } else {
                kind = .unsupported
            }
            return ExternalDisplay(id: display.id, name: display.name, kind: kind)
        }

        for (id, service) in matched where maxValues[id] == nil {
            if brightness[id] == nil, let saved = UserDefaults.standard.object(forKey: Self.defaultsKey(id)) as? Double {
                brightness[id] = saved
            }
            let version = writeVersions[id]
            let handle = DDCHandle(raw: service)
            queue.async {
                let service = handle.raw
                let reading = DDC.readBrightness(service)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        let manager = ExternalDisplayManager.shared
                        guard manager.services[id] == handle.raw else { return }
                        if let reading {
                            manager.maxValues[id] = reading.max
                            guard manager.writeVersions[id] == version else { return }
                            manager.brightness[id] = Double(reading.current) / Double(reading.max)
                        } else {
                            manager.maxValues[id] = 100
                        }
                    }
                }
            }
        }
    }

    private var writeVersions: [CGDirectDisplayID: Int] = [:]
    func setBrightness(_ value: Double, for id: CGDirectDisplayID) {
        writeVersions[id, default: 0] += 1
        let clamped = min(max(value, 0), 1)
        brightness[id] = clamped
        UserDefaults.standard.set(clamped, forKey: Self.defaultsKey(id))
        guard services[id] != nil else {
            if betterDisplayRunning {
                softwareDim(id, 1)
                sendToBetterDisplay(id, clamped)
            } else {
                softwareDim(id, clamped)
            }
            return
        }
        // Coalesce slider drags: at most one DDC write in flight per display,
        // always finishing on the latest value.
        pending[id] = clamped
        guard !inFlight.contains(id) else { return }
        inFlight.insert(id)
        flush(id)
    }

    private func flush(_ id: CGDirectDisplayID) {
        guard let service = services[id], let value = pending.removeValue(forKey: id) else {
            inFlight.remove(id)
            return
        }
        let raw = UInt16((value * Double(maxValues[id] ?? 100)).rounded())
        let handle = DDCHandle(raw: service)
        queue.async {
            _ = DDC.setBrightness(handle.raw, raw: raw)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { ExternalDisplayManager.shared.flush(id) }
            }
        }
    }

    // MARK: BetterDisplay hand-off

    private func sendToBetterDisplay(_ id: CGDirectDisplayID, _ value: Double) {
        betterDisplayPending[id] = value
        guard betterDisplayTimer == nil else { return }
        // At most ~8 requests/s while dragging; always ends on the latest value.
        betterDisplayTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { _ in
            MainActor.assumeIsolated {
                let manager = ExternalDisplayManager.shared
                manager.betterDisplayTimer = nil
                let pending = manager.betterDisplayPending
                manager.betterDisplayPending = [:]
                for (id, value) in pending { manager.openBetterDisplay(id, value) }
            }
        }
    }

    private func openBetterDisplay(_ id: CGDirectDisplayID, _ value: Double) {
        guard let name = displays.first(where: { $0.id == id })?.name else { return }
        var components = URLComponents()
        components.scheme = "betterdisplay"
        components.host = "set"
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "brightness", value: String(format: "%.2f", value)),
        ]
        guard let url = components.url else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open(url, configuration: configuration)
    }

    // MARK: Software dimming

    /// Dark click-through overlay over the whole screen. 1 = off.
    private func softwareDim(_ id: CGDirectDisplayID, _ value: Double) {
        let alpha = (1 - min(max(value, 0), 1)) * 0.85
        guard alpha > 0.005 else {
            dimWindows[id]?.orderOut(nil)
            dimWindows[id] = nil
            return
        }
        guard let screen = NSScreen.screens.first(where: { FullscreenDetector.displayID(of: $0) == id }) else { return }
        let window = dimWindows[id] ?? {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isOpaque = false
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.backgroundColor = .black
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.isReleasedWhenClosed = false
            window.sharingType = .none
            dimWindows[id] = window
            return window
        }()
        window.setFrame(screen.frame, display: true)
        window.alphaValue = alpha
        window.orderFrontRegardless()
    }

    private static func defaultsKey(_ id: CGDirectDisplayID) -> String {
        "ddc.brightness.\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
    }
}
