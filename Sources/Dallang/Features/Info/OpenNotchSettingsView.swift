import EventKit
import SwiftUI

/// Settings → 열린 노치: what the line under the usage gauges shows.
struct OpenNotchSettingsView: View {
    @AppStorage(NotchInfoItem.calendarKey) private var showCalendar = false
    @AppStorage(NotchInfoItem.batteryKey) private var showBattery = false
    @AppStorage(NotchInfoItem.systemKey) private var showSystem = false
    @AppStorage(NotchInfoItem.weatherKey) private var showWeather = false

    init() {}

    var body: some View {
        Form {
            Section {
                DetailToggle("다음 일정", detail: "오늘 남은 일정의 시간과 제목. 누르면 캘린더가 열려요.", isOn: $showCalendar)
                if showCalendar { CalendarAccessRow() }
                DetailToggle("배터리", detail: "맥과 연결된 블루투스 기기(최대 2개)의 남은 배터리.", isOn: $showBattery)
                DetailToggle("CPU·메모리", detail: "지금 사용률. 노치가 열려 있을 때만 측정해요.", isOn: $showSystem)
                DetailToggle("날씨", detail: "지금 있는 곳의 기온과 날씨. 켜면 위치 권한이 필요해요.", isOn: $showWeather)
                if showWeather { LocationAccessRow() }
            } header: {
                Text("위쪽에 표시할 정보")
            } footer: {
                if showWeather {
                    Text("날씨: Open-Meteo.com (CC BY 4.0). 약 1km로 뭉뚱그린 위치만 Open-Meteo에 보내고 저장하지 않아요.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: showWeather) { _, on in
            if on, WeatherService.shared.access == .notAsked { WeatherService.shared.requestAccess() }
        }
    }
}

/// Shown only while calendar access is missing.
struct CalendarAccessRow: View {
    @ObservedObject private var calendar = CalendarManager.shared

    init() {}

    var body: some View {
        if !calendar.hasFullAccess {
            HStack {
                Label("캘린더 접근 권한이 필요해요", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                Spacer()
                Button(calendar.authorizationStatus == .notDetermined ? "권한 허용…" : "설정 열기") {
                    if calendar.authorizationStatus == .notDetermined {
                        calendar.requestAccess()
                    } else {
                        calendar.openCalendarPrivacySettings()
                    }
                }
                .controlSize(.small)
            }
        }
    }
}

/// Shown only while the weather can't know where the Mac is.
struct LocationAccessRow: View {
    @ObservedObject private var weather = WeatherService.shared

    init() {}

    var body: some View {
        if weather.access != .allowed {
            HStack {
                Label("위치 접근 권한이 필요해요", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                Spacer()
                Button(weather.access == .notAsked ? "권한 허용…" : "설정 열기") { weather.requestAccess() }
                    .controlSize(.small)
            }
        } else if weather.locationFailed {
            Label("위치를 찾지 못했어요. Wi-Fi가 켜져 있는지 확인해 주세요.", systemImage: "location.slash")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}
