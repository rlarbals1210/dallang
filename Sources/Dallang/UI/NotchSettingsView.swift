import AppKit
import EventKit
import SwiftUI

/// Settings → 노치: how it looks, and what it shows open and closed.
struct NotchSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject private var music = MusicManager.shared
    @ObservedObject private var keys = MediaKeyInterceptor.shared
    @ObservedObject private var brightness = HUDBrightnessManager.shared
    @AppStorage(NotchInfoItem.calendarKey) private var showCalendar = false
    @AppStorage(NotchInfoItem.batteryKey) private var showBattery = false
    @AppStorage(NotchInfoItem.systemKey) private var showSystem = false
    @AppStorage(NotchInfoItem.weatherKey) private var showWeather = false

    var body: some View {
        Form {
            Section("모양") {
                ChoiceRow("배경", selection: $settings.backgroundStyle,
                          options: [("유리", DS.widgetStyleTag), ("검정", "black"), ("앨범 색상", "artwork")])
                LabeledContent("너비") {
                    HStack {
                        Slider(value: $settings.openWidth, in: 520...1200, step: 20)
                            .frame(width: 180)
                        Text("\(Int(settings.openWidth))")
                            .monospacedDigit()
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }
            Section {
                Toggle("음악", isOn: $music.mediaEnabled)
                if !music.adapterResourcesAvailable {
                    WarningRow(text: "재생 정보 부품이 없어 Spotify와 음악 앱만 보여요")
                }
                if music.automationPermissionDenied {
                    WarningRow(text: "Spotify나 음악 앱을 읽을 권한이 꺼져 있어요", button: "설정 열기") {
                        music.openAutomationSettings()
                    }
                }
                Toggle("일정", isOn: $showCalendar)
                if showCalendar { CalendarAccessRow() }
                Toggle("배터리", isOn: $showBattery)
                Toggle("CPU·메모리", isOn: $showSystem)
                DetailToggle("날씨", detail: "지금 있는 곳의 날씨예요. 위치 권한이 필요해요.", isOn: $showWeather)
                if showWeather { LocationAccessRow() }
            } header: {
                Text("열렸을 때")
            } footer: {
                if showWeather {
                    SettingsNote("날씨: Open-Meteo.com (CC BY 4.0). 약 1km로 뭉뚱그린 위치만 보내고 저장하지 않아요.")
                }
            }
            Section("닫혔을 때") {
                Toggle("음악", isOn: $settings.mediaLiveActivity)
                    .disabled(!music.mediaEnabled)
                Toggle("AI 작업", isOn: $settings.agentsLiveActivity)
                Toggle("일정", isOn: $settings.calendarLiveActivity)
                if settings.calendarLiveActivity, !showCalendar { CalendarAccessRow() }
                DetailToggle("볼륨·밝기", detail: "macOS 표시 대신 노치에 보여요. 손쉬운 사용 권한이 필요해요.", isOn: volumeKeys)
                if settings.replaceSystemHUD {
                    if !keys.axStatus {
                        WarningRow(text: "손쉬운 사용 권한이 필요해요", button: "설정 열기") {
                            if let url = URL(string: PermissionItem.mediaKeys.settingsLink) { NSWorkspace.shared.open(url) }
                        }
                    } else if keys.tapCreationFailed {
                        WarningRow(text: "키 입력을 받지 못했어요. 껐다 켜거나 Dallang을 다시 실행해 주세요.")
                    }
                    if !brightness.isAvailable {
                        SettingsNote("이 Mac의 밝기는 macOS가 직접 조절해요.")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            keys.refreshPermissionStatus()
            CalendarManager.shared.refresh()
        }
        .onChange(of: showWeather) { _, on in
            if on, WeatherService.shared.access == .notAsked { WeatherService.shared.requestAccess() }
        }
    }

    private var volumeKeys: Binding<Bool> {
        Binding(
            get: { settings.replaceSystemHUD },
            set: { on in
                settings.replaceSystemHUD = on
                if on && !keys.axStatus {
                    keys.requestPermission()
                } else {
                    keys.refreshPermissionStatus()
                }
            }
        )
    }
}

/// Shown only while calendar access is missing.
struct CalendarAccessRow: View {
    @ObservedObject private var calendar = CalendarManager.shared

    var body: some View {
        if !calendar.hasFullAccess {
            let canAsk = calendar.authorizationStatus == .notDetermined
            WarningRow(text: "캘린더 권한이 필요해요", button: canAsk ? "허용하기" : "설정 열기") {
                canAsk ? calendar.requestAccess() : calendar.openCalendarPrivacySettings()
            }
        }
    }
}

/// Shown only while the weather can't know where the Mac is.
struct LocationAccessRow: View {
    @ObservedObject private var weather = WeatherService.shared

    var body: some View {
        if weather.access != .allowed {
            WarningRow(text: "위치 권한이 필요해요", button: weather.access == .notAsked ? "허용하기" : "설정 열기") {
                weather.requestAccess()
            }
        } else if weather.locationFailed {
            WarningRow(text: "위치를 찾지 못했어요. Wi-Fi가 켜져 있는지 확인해 주세요.")
        }
    }
}
