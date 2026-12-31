import AppKit
import CoreAudio
import Combine
import Foundation

struct AudioOutputDevice: Identifiable, Equatable {
    let id: AudioObjectID
    let name: String
    let transport: UInt32

    var systemImage: String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeUSB: return "cable.connector"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "waveform"
        default: return "speaker.wave.2"
        }
    }
}

/// Lists audio output devices and switches the system default output.
/// Follows device hot-plug and default-output changes made elsewhere.
@MainActor
final class AudioOutputManager: ObservableObject {
    static let shared = AudioOutputManager()

    @Published private(set) var devices: [AudioOutputDevice] = []
    @Published private(set) var currentID = AudioObjectID(kAudioObjectUnknown)

    private var started = false
    private init() {}

    func start() {
        guard !started else { return }
        started = true
        listen(kAudioHardwarePropertyDevices)
        listen(kAudioHardwarePropertyDefaultOutputDevice)
        reload()
    }

    func select(_ id: AudioObjectID) {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = id
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
            UInt32(MemoryLayout<AudioObjectID>.size), &device
        )
        if status == noErr { currentID = id }
    }

    func reload() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = Self.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return }

        let found: [AudioOutputDevice] = ids.compactMap { id in
            guard Self.hasOutput(id), !Self.isHidden(id), let name = Self.name(of: id) else { return nil }
            return AudioOutputDevice(id: id, name: name, transport: Self.transport(of: id))
        }
        if found != devices { devices = found }

        var current = AudioObjectID(kAudioObjectUnknown)
        var currentAddress = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        var currentSize = UInt32(MemoryLayout<AudioObjectID>.size)
        if AudioObjectGetPropertyData(system, &currentAddress, 0, nil, &currentSize, &current) == noErr, current != currentID {
            currentID = current
        }
    }

    // MARK: - CoreAudio helpers

    private func listen(_ selector: AudioObjectPropertySelector) {
        var address = Self.address(selector)
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main
        ) { _, _ in
            MainActor.assumeIsolated { AudioOutputManager.shared.reload() }
        }
    }

    private static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func hasOutput(_ id: AudioObjectID) -> Bool {
        var address = address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func isHidden(_ id: AudioObjectID) -> Bool {
        var address = address(kAudioDevicePropertyIsHidden)
        guard AudioObjectHasProperty(id, &address) else { return false }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func name(of id: AudioObjectID) -> String? {
        var address = address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr,
              let value = name?.takeRetainedValue() else { return nil }
        return value as String
    }

    private static func transport(of id: AudioObjectID) -> UInt32 {
        var address = address(kAudioDevicePropertyTransportType)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value)
        return value
    }
}

// MARK: - Model-specific icons (AirPods Pro / Max / …)

extension AudioOutputManager {
    /// Icon for an output: AirPods model / Beats / headphones when it can
    /// tell, else the transport icon. Names are checked first ("…의 AirPods
    /// Pro"); renamed Bluetooth devices fall back to their product ID, read
    /// once from system_profiler in the background and cached.
    func symbol(for device: AudioOutputDevice) -> String {
        if let model = Self.modelSymbol(fromName: device.name) { return model }
        let isBluetooth = device.transport == kAudioDeviceTransportTypeBluetooth
            || device.transport == kAudioDeviceTransportTypeBluetoothLE
        if isBluetooth {
            if let cached = ModelCache.byName[device.name] { return cached }
            ModelCache.lookup(device.name)
            return "headphones"
        }
        return device.systemImage
    }

    /// First of `candidates` that exists on this macOS (symbol names changed
    /// across SF Symbols versions, e.g. airpodspro → airpods.pro).
    static func available(_ candidates: [String]) -> String {
        for name in candidates where NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            return name
        }
        return candidates.last ?? "headphones"
    }

    static func modelSymbol(fromName name: String) -> String? {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return available(["airpods.max", "airpodsmax", "headphones"]) }
        if lower.contains("airpods pro") { return available(["airpods.pro", "airpodspro", "airpods", "headphones"]) }
        if lower.contains("airpods") { return available(["airpods.gen3", "airpods", "headphones"]) }
        if lower.contains("beats") { return available(["beats.headphones", "headphones"]) }
        if lower.contains("headphone") || lower.contains("헤드폰") || lower.contains("buds") {
            return "headphones"
        }
        return nil
    }

    /// Apple Bluetooth product IDs → symbol.
    static func modelSymbol(fromProductID id: Int) -> String? {
        switch id {
        case 0x200A, 0x201F:
            return available(["airpods.max", "airpodsmax", "headphones"])
        case 0x200E, 0x2014, 0x2024, 0x2027:
            return available(["airpods.pro", "airpodspro", "airpods", "headphones"])
        case 0x2013, 0x2019, 0x201B:
            return available(["airpods.gen3", "airpods", "headphones"])
        case 0x2002, 0x200F:
            return available(["airpods", "headphones"])
        default:
            return nil
        }
    }

    @MainActor
    enum ModelCache {
        static var byName: [String: String] = [:]
        private static var pending: Set<String> = []

        static func lookup(_ name: String) {
            guard !pending.contains(name) else { return }
            pending.insert(name)
            Task.detached(priority: .utility) {
                let ids = AudioOutputManager.connectedProductIDs()
                await MainActor.run {
                    for (deviceName, id) in ids {
                        byName[deviceName] = AudioOutputManager.modelSymbol(fromProductID: id) ?? "headphones"
                    }
                    if byName[name] == nil { byName[name] = "headphones" }
                    AudioOutputManager.shared.objectWillChange.send()
                }
            }
        }
    }

    /// name → product ID of connected Bluetooth devices.
    nonisolated static func connectedProductIDs() -> [String: Int] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [:] }
        var result: [String: Int] = [:]
        for controller in controllers {
            for key in ["device_connected", "device_not_connected"] {
                guard let list = controller[key] as? [[String: Any]] else { continue }
                for entry in list {
                    for (deviceName, value) in entry {
                        guard let props = value as? [String: Any],
                              let raw = props["device_productID"] as? String else { continue }
                        let hex = raw.lowercased().replacingOccurrences(of: "0x", with: "")
                        if let id = Int(hex, radix: 16) { result[deviceName] = id }
                    }
                }
            }
        }
        return result
    }
}
