import Combine
import CoreAudio
import Foundation

/// Warns in the closed notch when the headphones you're listening on
/// (AirPods etc.) drop to 15 % or below. Checks every 5 minutes while a
/// Bluetooth output is selected, plus shortly after switching to one.
@MainActor
final class HeadphoneBatteryWatcher {
    static let shared = HeadphoneBatteryWatcher()

    private var timer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    /// Devices already warned about (cleared once they're back above 20 %).
    private var warned: Set<String> = []
    static let threshold = 15

    private init() {}

    /// Set by the connect announcement when it already showed a low level.
    func markWarned(_ name: String) {
        warned.insert(name)
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            MainActor.assumeIsolated { HeadphoneBatteryWatcher.shared.check() }
        }
        timer?.tolerance = 30
        AudioOutputManager.shared.$currentID
            .removeDuplicates()
            .debounce(for: .seconds(5), scheduler: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { HeadphoneBatteryWatcher.shared.check() } }
            .store(in: &cancellables)
    }

    private var currentOutputName: String? {
        let output = AudioOutputManager.shared
        return output.devices.first(where: { $0.id == output.currentID })?.name
    }

    private func check() {
        guard let name = currentOutputName else { return }
        // Only worth a system_profiler run when the output is Bluetooth-ish.
        let output = AudioOutputManager.shared
        let isBluetooth = output.devices.contains {
            ($0.name == name || $0.name.hasPrefix(name)) &&
            ($0.transport == kAudioDeviceTransportTypeBluetooth || $0.transport == kAudioDeviceTransportTypeBluetoothLE)
        }
        guard isBluetooth else { return }
        Task {
            await BluetoothBatteryService.shared.refresh()
            guard let device = BluetoothBatteryService.shared.devices.first(where: { $0.name == name }) else { return }
            let buds = device.levels.filter { $0.label != "케이스" }
            guard let lowest = buds.map(\.percent).min() else { return }
            if lowest > 20 {
                warned.remove(name)
            } else if lowest <= Self.threshold, !warned.contains(name) {
                warned.insert(name)
                NotchAlertCoordinator.shared.show(
                    NotchAlert(style: .symbol(AudioOutputManager.modelSymbol(fromName: name) ?? "headphones"),
                               title: "배터리 부족",
                               detail: buds.map { level -> String in
                                   let short = level.label == "왼쪽" ? "왼" : (level.label == "오른쪽" ? "오" : "")
                                   return short.isEmpty ? "\(level.percent)%" : "\(short) \(level.percent)%"
                               }.joined(separator: " · "),
                               value: "\(lowest)%",
                               tint: .orange),
                    duration: 6)
            }
        }
    }
}
