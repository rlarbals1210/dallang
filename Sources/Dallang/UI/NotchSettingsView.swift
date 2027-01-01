import AppKit
import SwiftUI

extension Notification.Name {
    /// `object`: true while the notch should be open to show a change.
    static let dallangPreviewNotch = Notification.Name("Dallang.previewNotch")
}

/// Settings → 노치: how it looks, and what it shows open and closed.
struct NotchSettingsView: View {
    @State private var tab = 0

    private static let tabs = [
        TabTitle(name: "모양", symbol: "paintbrush.fill", color: Color(nsColor: .systemBlue)),
        TabTitle(name: "열렸을 때", symbol: "rectangle.expand.vertical", color: Color(nsColor: .systemIndigo)),
        TabTitle(name: "닫혔을 때", symbol: "rectangle.compress.vertical", color: Color(nsColor: .systemGray)),
    ]

    var body: some View {
        SwipeTabs(tabs: Self.tabs, index: $tab) { index in
            switch index {
            case 0: NotchLookSettings()
            case 1: OpenNotchSettings()
            default: ClosedNotchSettings()
            }
        }
        .onAppear { CalendarManager.shared.refresh() }
    }
}

private struct NotchLookSettings: View {
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject private var usage = AgentUsageManager.shared
    @State private var dragging = false

    /// The usage gauges that are on have to fit.
    private var minimum: Double { NotchWidth.minimum(usage.enabledProviders.count) }

    private var width: Binding<Double> {
        Binding(get: { min(NotchWidth.maximum, max(minimum, settings.openWidth)) },
                set: { value in
                    guard value != settings.openWidth else { return }
                    settings.openWidth = value
                    if !dragging { // a key or VoiceOver: a short look
                        preview(true)
                        preview(false)
                    }
                })
    }

    var body: some View {
        Form {
            Section {
                ChoiceRow("배경", selection: $settings.backgroundStyle,
                          options: [("유리", DS.widgetStyleTag, "배경을 유리처럼 흐리게 비춰요. 라이트 모드에서는 밝은 유리가 돼요."),
                                    ("검정", "black", "노치 배경을 검게 표시해요."),
                                    ("앨범 색상", "artwork", "재생 중인 앨범의 색을 배경에 입혀요.")])
                LabeledContent {
                    HStack {
                        Slider(value: width, in: minimum...NotchWidth.maximum, step: 20) { editing in
                            dragging = editing
                            preview(editing)
                        }
                        .accessibilityLabel("노치 너비")
                        .frame(width: 200)
                        Text("\(Int(width.wrappedValue))")
                            .monospacedDigit()
                            .frame(width: 38, alignment: .trailing)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("너비")
                        SettingsNote("조절하는 동안 노치가 열려서 바로 볼 수 있어요.")
                    }
                }
            }
        }
        .onDisappear { if dragging { preview(false) } }
    }

    private func preview(_ on: Bool) {
        NotificationCenter.default.post(name: .dallangPreviewNotch, object: on)
    }
}

private struct OpenNotchSettings: View {
    @AppStorage(NotchInfoItem.calendarKey) private var showCalendar = false
    @AppStorage(NotchInfoItem.weatherKey) private var showWeather = false
    @AppStorage(NotchInfoItem.batteryKey) private var showBattery = false
    @AppStorage(NotchInfoItem.cpuKey) private var showCPU = false
    @AppStorage(NotchInfoItem.memoryKey) private var showMemory = false
    @AppStorage(NotchInfoItem.gpuKey) private var showGPU = false
    @AppStorage(NotchInfoItem.temperatureKey) private var showTemperature = false
    @AppStorage(NotchInfoItem.networkKey) private var showNetwork = false

    var body: some View {
        Form {
            Section {
                DetailToggle("일정", detail: "다음 일정의 시간과 제목을 보여줘요. 캘린더 권한이 필요해요.", isOn: $showCalendar)
                if showCalendar { CalendarAccessRow() }
                DetailToggle("날씨", detail: "지금 있는 곳의 기온과 날씨를 보여줘요. 위치 권한과 인터넷이 필요해요.", isOn: $showWeather)
                if showWeather { LocationAccessRow() }
                DetailToggle("배터리", detail: "맥과 연결된 기기의 남은 배터리를 보여줘요.", isOn: $showBattery)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if showWeather {
                        SettingsNote("날씨: Open-Meteo.com (CC BY 4.0). 약 1km로 뭉뚱그린 위치만 보내고 저장하지 않아요.")
                    }
                    SettingsNote("음악, 다운로드, 빠른 버튼은 기능에서 켜고 꺼요.")
                }
            }
            Section {
                DetailToggle("CPU", detail: "맥이 지금 계산에 쓰고 있는 비율이에요.", isOn: $showCPU)
                DetailToggle("GPU", detail: "맥이 지금 화면을 그리는 데 쓰고 있는 비율이에요.", isOn: $showGPU)
                DetailToggle("온도", detail: "맥 칩의 평균 온도예요.", isOn: $showTemperature)
                DetailToggle("메모리", detail: "앱과 시스템이 쓰고 있는 메모리의 비율이에요.", isOn: $showMemory)
                DetailToggle("네트워크", detail: "지금 1초에 받고 보내는 양이에요.", isOn: $showNetwork)
            } header: {
                Text("맥 상태")
            } footer: {
                SettingsNote("노치가 열려 있을 때만 재요. 많이 켜면 두 줄로 보여요.")
            }
        }
        .onChange(of: showWeather) { _, on in
            if on, WeatherService.shared.access == .notAsked { WeatherService.shared.requestAccess() }
        }
    }
}

private struct ClosedNotchSettings: View {
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject private var music = MusicManager.shared
    @AppStorage(LockNotch.enabledKey) private var showLock = true

    var body: some View {
        Form {
            Section {
                DetailToggle("음악", detail: music.mediaEnabled ? "재생 중인 음악의 커버와 움직이는 막대를 보여줘요."
                                                            : "기능에서 음악을 켜면 쓸 수 있어요.",
                             isOn: $settings.mediaLiveActivity)
                    .disabled(!music.mediaEnabled)
                DetailToggle("AI 작업", detail: "연결한 AI가 작업 중인지 보여줘요.", isOn: $settings.agentsLiveActivity)
                DetailToggle("일정", detail: "곧 시작하는 일정을 보여줘요. 캘린더 권한이 필요해요.", isOn: $settings.calendarLiveActivity)
                if settings.calendarLiveActivity { CalendarAccessRow() }
                DetailToggle("화면 잠금", detail: "맥을 잠그면 자물쇠가 보이고, 잠금을 풀면 체크로 바뀌어요.", isOn: $showLock)
            }
        }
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
