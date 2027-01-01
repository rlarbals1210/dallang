import AppKit
import Combine
import CoreAudio
import SwiftUI

/// A connected Bluetooth device and whatever battery levels macOS reports.
struct BluetoothBatteryDevice: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let minorType: String
    /// (label, percent) — e.g. ("왼쪽", 80), ("케이스", 60), or ("배터리", 45).
    let levels: [Level]

    struct Level: Equatable {
        let label: String
        let percent: Int
    }

    var lowest: Int? { levels.map(\.percent).min() }

    var symbolName: String {
        let lower = name.lowercased()
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods") { return "airpods" }
        switch minorType.lowercased() {
        case let type where type.contains("headphone") || type.contains("headset"): return "headphones"
        case let type where type.contains("speaker"): return "hifispeaker.fill"
        case let type where type.contains("keyboard"): return "keyboard"
        case let type where type.contains("mouse"): return "computermouse"
        case let type where type.contains("trackpad"): return "rectangle.and.hand.point.up.left"
        case let type where type.contains("gamepad") || type.contains("controller"): return "gamecontroller"
        default: return "dot.radiowaves.left.and.right"
        }
    }

    var summary: String {
        levels.map { "\($0.label) \($0.percent)%" }.joined(separator: " · ")
    }
}

/// Reads battery levels of connected Bluetooth devices from
/// `system_profiler SPBluetoothDataType` (no Bluetooth permission needed)
/// and flashes them in the notch when a device connects.
@MainActor
final class BluetoothBatteryService: ObservableObject {
    static let shared = BluetoothBatteryService()
    /// Same switch as the plain connect / disconnect alerts. Off until chosen:
    /// turning it on is what asks for the Bluetooth permission.
    static let enabledKey = "systemEvents.bluetoothLiveActivity"

    @Published private(set) var devices: [BluetoothBatteryDevice] = []
    @Published private(set) var isLoading = false

    private var lastRefresh = Date.distantPast
    /// The running system_profiler read; later callers wait for it instead
    /// of returning early with stale data.
    private var inFlight: Task<Void, Never>?
    /// A device can arrive twice (Bluetooth event + audio device list) —
    /// one alert per connection.
    private var lastAnnounced: [String: Date] = [:]
    private var knownAudioBluetooth: Set<String> = []
    private var cancellables: Set<AnyCancellable> = []
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true

        // Headphones/speakers: detected through the audio device list, which
        // needs no Bluetooth permission.
        knownAudioBluetooth = Self.bluetoothAudioNames(AudioOutputManager.shared.devices)
        AudioOutputManager.shared.$devices
            .dropFirst()
            .sink { [weak self] devices in
                guard let self else { return }
                let names = BluetoothBatteryService.bluetoothAudioNames(devices)
                let added = names.subtracting(self.knownAudioBluetooth)
                self.knownAudioBluetooth = names
                for name in added { self.announce(name) }
            }
            .store(in: &cancellables)

        // Keyboards/mice/etc: only when the Bluetooth live activity is on.
        BluetoothMonitor.shared.events
            .filter(\.connected)
            .sink { [weak self] event in
                guard let self, !self.knownAudioBluetooth.contains(event.deviceName) else { return }
                self.announce(event.deviceName)
            }
            .store(in: &cancellables)
    }

    /// Refresh unless data is younger than `maxAge` seconds.
    func refreshIfNeeded(maxAge: TimeInterval = 30) {
        guard Date().timeIntervalSince(lastRefresh) > maxAge else { return }
        Task { await refresh() }
    }

    func refresh() async {
        if let inFlight {
            await inFlight.value
            return
        }
        let task = Task { @MainActor in
            self.isLoading = true
            let result = await Task.detached(priority: .utility) { BluetoothBatteryService.readSystemProfiler() }.value
            self.devices = result
            self.lastRefresh = Date()
            self.isLoading = false
        }
        inFlight = task
        await task.value
        inFlight = nil
    }

    /// Battery values appear a few seconds after connecting — wait, then show.
    private func announce(_ name: String) {
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        if let last = lastAnnounced[name], Date().timeIntervalSince(last) < 20 { return }
        lastAnnounced[name] = Date()
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
            await refresh()
            guard UserDefaults.standard.bool(forKey: Self.enabledKey),
                  knownAudioBluetooth.contains(name) || devices.contains(where: { $0.name == name }) else { return }
            // One alert per connection (the plain "connected" wing is
            // skipped while this is on): name + battery when known.
            let device = devices.first(where: { $0.name == name })
            let buds = (device?.levels ?? []).filter { $0.label != "케이스" }
            let battery = buds.map { level -> String in
                let short = level.label == "왼쪽" ? "왼" : (level.label == "오른쪽" ? "오" : "")
                return short.isEmpty ? "\(level.percent)%" : "\(short) \(level.percent)%"
            }.joined(separator: " · ")
            let lowest = buds.map(\.percent).min() ?? 100
            let low = lowest <= 20
            // Already shown here in orange — the low-battery watcher
            // shouldn't repeat it a second later.
            if lowest <= HeadphoneBatteryWatcher.threshold {
                HeadphoneBatteryWatcher.shared.markWarned(name)
            }
            let symbol = AudioOutputManager.modelSymbol(fromName: name)
                ?? device.map { AudioOutputManager.available([$0.symbolName, "headphones"]) }
                ?? "headphones"
            NotchAlertCoordinator.shared.show(
                NotchAlert(style: .symbol(symbol), title: name,
                           detail: battery.isEmpty ? "연결됨" : battery, value: buds.isEmpty ? "연결됨" : "\(lowest)%",
                           tint: low ? .orange : .white),
                duration: 4
            )
        }
    }

    private static func bluetoothAudioNames(_ devices: [AudioOutputDevice]) -> Set<String> {
        Set(devices.filter {
            $0.transport == kAudioDeviceTransportTypeBluetooth || $0.transport == kAudioDeviceTransportTypeBluetoothLE
        }.map(\.name))
    }

    // MARK: - system_profiler

    nonisolated private static func readSystemProfiler() -> [BluetoothBatteryDevice] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }

        var result: [BluetoothBatteryDevice] = []
        for controller in controllers {
            guard let connected = controller["device_connected"] as? [[String: Any]] else { continue }
            for entry in connected {
                for (name, value) in entry {
                    guard let props = value as? [String: Any] else { continue }
                    var levels: [BluetoothBatteryDevice.Level] = []
                    for (key, label) in [("device_batteryLevelLeft", "왼쪽"),
                                         ("device_batteryLevelRight", "오른쪽"),
                                         ("device_batteryLevelCase", "케이스"),
                                         ("device_batteryLevelMain", "배터리"),
                                         ("device_batteryLevel", "배터리")] {
                        if let raw = props[key] as? String,
                           let percent = Int(raw.filter(\.isNumber)),
                           !levels.contains(where: { $0.label == label }) {
                            levels.append(.init(label: label, percent: percent))
                        }
                    }
                    result.append(BluetoothBatteryDevice(
                        name: name,
                        minorType: props["device_minorType"] as? String ?? "",
                        levels: levels))
                }
            }
        }
        return result.sorted { $0.name < $1.name }
    }
}
