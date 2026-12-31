import EventKit
import SwiftUI

/// Optional items in the open notch's status area. All off by default;
/// Settings → 노치 turns them on.
enum NotchInfoItem {
    static let calendarKey = "openNotch.info.calendar"
    static let batteryKey = "openNotch.info.battery"
    static let systemKey = "openNotch.info.system"
    static let cpuKey = "openNotch.info.cpu"
    static let memoryKey = "openNotch.info.memory"
    static let gpuKey = "openNotch.info.gpu"
    static let temperatureKey = "openNotch.info.temperature"
    static let networkKey = "openNotch.info.network"

    static func migrate(_ defaults: UserDefaults) {
        guard let old = defaults.object(forKey: systemKey) as? Bool else { return }
        for key in [cpuKey, memoryKey] where defaults.object(forKey: key) == nil {
            defaults.set(old, forKey: key)
        }
        defaults.removeObject(forKey: systemKey)
    }

    static func resetSystem(_ defaults: UserDefaults) {
        for key in [systemKey, cpuKey, memoryKey, gpuKey, temperatureKey, networkKey] { defaults.removeObject(forKey: key) }
    }
    static let weatherKey = "openNotch.info.weather"
}

/// The enabled items on one thin line, or on two when they need more room.
/// Resolves to nothing when all are off.
struct NotchInfoRow: View {
    @AppStorage(NotchInfoItem.calendarKey) private var showCalendar = false
    @AppStorage(NotchInfoItem.batteryKey) private var showBattery = false
    @AppStorage(NotchInfoItem.cpuKey) private var showCPU = false
    @AppStorage(NotchInfoItem.memoryKey) private var showMemory = false
    @AppStorage(NotchInfoItem.gpuKey) private var showGPU = false
    @AppStorage(NotchInfoItem.temperatureKey) private var showTemperature = false
    @AppStorage(NotchInfoItem.networkKey) private var showNetwork = false
    @AppStorage(NotchInfoItem.weatherKey) private var showWeather = false

    init() {}

    private var showSystem: Bool { showCPU || showMemory || showGPU || showTemperature || showNetwork }
    private var showOthers: Bool { showCalendar || showBattery || showWeather }

    var body: some View {
        if showOthers || showSystem {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) {
                    if showCalendar { CalendarInfo() }
                    if showBattery { BatteryInfo() }
                    if showSystem { system }
                    if showWeather { WeatherInfo() }
                }
                .frame(height: 22)
                VStack(alignment: .leading, spacing: 0) {
                    if showOthers {
                        HStack(spacing: 18) {
                            if showCalendar { CalendarInfo() }
                            if showBattery { BatteryInfo() }
                            if showWeather { WeatherInfo() }
                        }
                        .frame(height: 22)
                    }
                    if showSystem { system.frame(height: 22) }
                }
            }
        }
    }

    private var system: some View {
        SystemInfo(cpu: showCPU, gpu: showGPU, temperature: showTemperature, memory: showMemory, network: showNetwork)
    }
}

/// Icon + short text, in the status row's type scale.
private struct InfoLabel: View {
    let icon: String
    let text: String
    /// Warnings only; normal text stays white with a quieter icon.
    var tint: Color? = nil
    var fixed = true

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint ?? Color.white.opacity(0.6))
            Text(text)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(tint ?? Color.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .fixedSize(horizontal: fixed, vertical: true)
    }
}

/// Small grey name + value, where an icon alone would leave people guessing.
private struct StatLabel: View {
    let name: String
    let value: String

    var body: some View {
        HStack(spacing: 4) {
            Text(name).foregroundStyle(.white.opacity(0.55))
            Text(value).foregroundStyle(.white.opacity(0.9))
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

private struct CalendarInfo: View {
    @ObservedObject private var calendar = CalendarManager.shared

    init() {}

    var body: some View {
        Group {
            if !calendar.hasFullAccess {
                Button {
                    if calendar.authorizationStatus == .notDetermined {
                        calendar.requestAccess()
                    } else {
                        calendar.openCalendarPrivacySettings()
                    }
                } label: {
                    InfoLabel(icon: "calendar", text: "캘린더 권한 필요", tint: Color(nsColor: .systemOrange))
                }
                .buttonStyle(.notch)
                .notchHelp("캘린더 접근을 허용하면 다음 일정을 볼 수 있어요.")
            } else if let event = calendar.nextEvent {
                Button { calendar.openInCalendarApp(event) } label: {
                    // Gives way first when the row gets tight.
                    InfoLabel(icon: "calendar",
                              text: time(event.startDate) + " " + clippedForWing(event.title ?? "일정", limit: 18),
                              fixed: false)
                }
                .buttonStyle(.notch)
                .notchHelp("\(event.title ?? "일정") · 누르면 캘린더에서 열어요.")
            } else {
                InfoLabel(icon: "calendar", text: "남은 일정 없음")
                    .notchHelp("지금 보여줄 다음 일정이 없어요.")
            }
        }
        .onAppear { calendar.refresh() }
    }

    private func time(_ start: Date?) -> String {
        guard let start, start > Date() else { return "지금" }
        return start.formatted(date: .omitted, time: .shortened)
    }
}

private struct BatteryInfo: View {
    @ObservedObject private var mac = BatteryMonitor.shared
    @ObservedObject private var bluetooth = BluetoothBatteryService.shared

    init() {}

    private struct Device: Identifiable {
        let id: String
        let symbol: String
        let percent: Int
    }

    private var devices: [Device] {
        bluetooth.devices.compactMap { device in
            // The earbuds matter, not their case.
            let levels = device.levels.filter { $0.label != "케이스" }
            guard let percent = levels.map(\.percent).min() else { return nil }
            let symbol = AudioOutputManager.modelSymbol(fromName: device.name)
                ?? AudioOutputManager.available([device.symbolName, "headphones"])
            return Device(id: device.name, symbol: symbol, percent: percent)
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            if mac.hasBattery {
                InfoLabel(icon: mac.isCharging ? "battery.100percent.bolt" : macSymbol, text: "\(mac.percentage)%",
                          tint: tint(mac.percentage, charging: mac.isPluggedIn))
                    .notchHelp(mac.isCharging ? "맥 배터리를 충전하고 있어요." : "맥에 남은 배터리예요.")
            }
            ForEach(devices.prefix(2)) { device in
                InfoLabel(icon: device.symbol, text: "\(device.percent)%", tint: tint(device.percent, charging: false))
                    .notchHelp("\(device.id)의 남은 배터리예요.")
            }
        }
        .onAppear { bluetooth.refreshIfNeeded(maxAge: 120) }
    }

    private var macSymbol: String {
        switch mac.percentage {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private func tint(_ percent: Int, charging: Bool) -> Color? {
        percent <= 20 && !charging ? Color(nsColor: .systemOrange) : nil
    }
}

private struct SystemInfo: View {
    @ObservedObject private var load = SystemLoadMonitor.shared

    let cpu: Bool
    let gpu: Bool
    let temperature: Bool
    let memory: Bool
    let network: Bool

    var body: some View {
        HStack(spacing: 12) {
            if cpu {
                StatLabel(name: "CPU", value: load.cpu.map { "\($0)%" } ?? "—")
                    .notchHelp("맥이 지금 계산에 쓰고 있는 CPU의 비율이에요.")
            }
            if gpu {
                StatLabel(name: "GPU", value: load.gpu.map { "\($0)%" } ?? "—")
                    .notchHelp("맥이 지금 화면을 그리는 데 쓰고 있는 GPU의 비율이에요.")
            }
            if temperature {
                InfoLabel(icon: "thermometer.medium", text: load.temperature.map { "\($0)°" } ?? "—",
                          tint: (load.temperature ?? 0) >= 95 ? Color(nsColor: .systemOrange) : nil)
                    .notchHelp("맥 칩의 평균 온도예요. 작업이 많으면 80°를 넘기도 해요.")
            }
            if memory {
                StatLabel(name: "메모리", value: load.memory.map { "\($0)%" } ?? "—")
                    .notchHelp("앱과 시스템이 사용하는 메모리의 비율이에요.")
            }
            if network {
                HStack(spacing: 6) {
                    speed("arrow.down", load.network?.down)
                    speed("arrow.up", load.network?.up)
                }
                .notchHelp("지금 1초에 받고 보내는 양이에요.")
            }
        }
        .task { await load.run() }
    }

    /// Wide enough for "99.9MB", so the row doesn't shake as the numbers change.
    private func speed(_ icon: String, _ value: Double?) -> some View {
        InfoLabel(icon: icon, text: value.map(SystemSensors.speedText) ?? "—")
            .frame(minWidth: 62, alignment: .leading)
    }
}

private struct WeatherInfo: View {
    @ObservedObject private var weather = WeatherService.shared

    init() {}

    var body: some View {
        Group {
            if weather.access != .allowed {
                Button { weather.requestAccess() } label: {
                    InfoLabel(icon: "location.slash", text: "위치 권한 필요", tint: Color(nsColor: .systemOrange))
                }
                .buttonStyle(.notch)
                .notchHelp("위치 접근을 허용하면 지금 있는 곳의 날씨를 볼 수 있어요.")
            } else if let now = weather.current {
                InfoLabel(icon: now.symbol, text: "\(now.temperature)° \(now.text)")
                    .notchHelp("현재 위치의 날씨예요. Open-Meteo에서 받아와요.")
            } else {
                InfoLabel(icon: "cloud", text: "—")
                    .notchHelp(weather.locationFailed ? "위치를 찾지 못했어요" : "날씨를 기다리는 중이에요")
            }
        }
        .task(id: weather.access) { weather.refreshIfNeeded() }
    }
}
