import EventKit
import SwiftUI

/// Optional items in the open notch's status area. All off by default;
/// Settings → 열린 노치 turns them on.
enum NotchInfoItem {
    static let calendarKey = "openNotch.info.calendar"
    static let batteryKey = "openNotch.info.battery"
    static let systemKey = "openNotch.info.system"
    static let weatherKey = "openNotch.info.weather"
}

/// One thin line of the enabled items. Resolves to nothing when all are off.
struct NotchInfoRow: View {
    @AppStorage(NotchInfoItem.calendarKey) private var showCalendar = false
    @AppStorage(NotchInfoItem.batteryKey) private var showBattery = false
    @AppStorage(NotchInfoItem.systemKey) private var showSystem = false
    @AppStorage(NotchInfoItem.weatherKey) private var showWeather = false

    init() {}

    var body: some View {
        if showCalendar || showBattery || showSystem || showWeather {
            HStack(spacing: 18) {
                if showCalendar { CalendarInfo() }
                if showBattery { BatteryInfo() }
                if showSystem { SystemInfo() }
                if showWeather { WeatherInfo() }
            }
            .frame(height: 22)
        }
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
            } else if let event = calendar.nextEvent {
                Button { calendar.openInCalendarApp(event) } label: {
                    // Gives way first when the row gets tight.
                    InfoLabel(icon: "calendar",
                              text: time(event.startDate) + " " + clippedForWing(event.title ?? "일정", limit: 18),
                              fixed: false)
                }
                .buttonStyle(.notch)
                .help(event.title ?? "일정")
            } else {
                InfoLabel(icon: "calendar", text: "남은 일정 없음")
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
                    .help(mac.isCharging ? "맥 배터리 · 충전 중" : "맥 배터리")
            }
            ForEach(devices.prefix(2)) { device in
                InfoLabel(icon: device.symbol, text: "\(device.percent)%", tint: tint(device.percent, charging: false))
                    .help(device.id)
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

    init() {}

    var body: some View {
        HStack(spacing: 10) {
            InfoLabel(icon: "cpu", text: load.cpu.map { "\($0)%" } ?? "—").help("CPU 사용률")
            InfoLabel(icon: "memorychip", text: load.memory.map { "\($0)%" } ?? "—").help("메모리 사용률")
        }
        .task { await load.run() }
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
            } else if let now = weather.current {
                InfoLabel(icon: now.symbol, text: "\(now.temperature)° \(now.text)")
                    .help("지금 있는 곳 · 날씨: Open-Meteo")
            } else {
                InfoLabel(icon: "cloud", text: "—")
                    .help(weather.locationFailed ? "위치를 찾지 못했어요" : "날씨를 기다리는 중이에요")
            }
        }
        .task(id: weather.access) { weather.refreshIfNeeded() }
    }
}
