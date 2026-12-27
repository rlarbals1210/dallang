import EventKit
import SwiftUI

/// Settings → 열린 노치: what the line under the usage gauges shows.
struct OpenNotchSettingsView: View {
    @AppStorage(NotchInfoItem.calendarKey) private var showCalendar = false
    @AppStorage(NotchInfoItem.batteryKey) private var showBattery = false
    @AppStorage(NotchInfoItem.systemKey) private var showSystem = false
    @AppStorage(NotchInfoItem.weatherKey) private var showWeather = false
    @ObservedObject private var weather = WeatherService.shared
    @State private var city = ""

    init() {}

    var body: some View {
        Form {
            Section {
                DetailToggle("다음 일정", detail: "오늘 남은 일정의 시간과 제목. 누르면 캘린더가 열려요.", isOn: $showCalendar)
                if showCalendar { CalendarAccessRow() }
                DetailToggle("배터리", detail: "맥과 연결된 블루투스 기기(최대 2개)의 남은 배터리.", isOn: $showBattery)
                DetailToggle("CPU·메모리", detail: "지금 사용률. 노치가 열려 있을 때만 측정해요.", isOn: $showSystem)
                DetailToggle("날씨", detail: "정한 도시의 기온과 날씨. 위치 권한은 쓰지 않아요.", isOn: $showWeather)
                if showWeather { cityRow }
            } header: {
                Text("위쪽에 표시할 정보")
            } footer: {
                if showWeather {
                    Text("날씨: Open-Meteo.com (CC BY 4.0). 도시 이름은 Apple 위치 검색에, 대략적인 좌표는 Open-Meteo에 보내요.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { city = weather.place?.name ?? "" }
        .onChange(of: weather.place) { _, place in city = place?.name ?? "" }
    }

    private var cityRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("도시")
                Spacer(minLength: 8)
                if weather.searching { ProgressView().controlSize(.mini) }
                TextField("도시", text: $city, prompt: Text("예: 수원, 부산, 도쿄"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .frame(width: 150)
                    .onSubmit(search)
                Button("저장", action: search)
                    .disabled(weather.searching || city.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let message = weather.message {
                Text(message).font(.system(size: 10.5)).foregroundStyle(.orange)
            }
        }
    }

    private func search() {
        let query = city
        Task { await weather.setPlace(query) }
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
