import AppKit
import SwiftUI

/// Home-tab side column: system volume, built-in display brightness and the
/// audio output picker.
struct QuickControlsView: View {
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject private var volume = HUDVolumeManager.shared
    @ObservedObject private var brightness = HUDBrightnessManager.shared
    @ObservedObject private var output = AudioOutputManager.shared
    @ObservedObject private var externals = ExternalDisplayManager.shared
    @ObservedObject private var bluetooth = BluetoothBatteryService.shared

    /// Brightness has no change notification — poll while visible so the
    /// slider follows the keyboard keys and Control Center.
    /// One shared 1 s timer. A `let` on the view created a new timer every
    /// time the view struct was rebuilt.
    private static let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    @ObservedObject private var macBattery = BatteryMonitor.shared
    @ObservedObject private var nightShift = NightShiftController.shared
    @ObservedObject private var quickActions = QuickActions.shared
    @ObservedObject private var microphone = MicrophoneMute.shared
    @Environment(\.notchCardRadius) private var cardRadius

    /// Single-screen notch: cards side by side so everything fits without
    /// scrolling.
    var horizontal = false

    var body: some View {
        Group {
            if horizontal {
                controlCenter
            } else if settings.isWidgetStyle {
                verticalWidgetLayout
            } else {
                classicLayout
            }
        }
        .onAppear {
            brightness.refresh()
        }
        .task {
            // These ask other processes: not while the notch is still opening.
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            output.reload()
            // Displays are rescanned on screen changes. Bluetooth batteries
            // come from system_profiler (slow): background, at most every 2 min.
            bluetooth.refreshIfNeeded(maxAge: 120)
            nightShift.refresh()
        }
        .onReceive(Self.tick) { _ in brightness.refresh() }
    }

    // MARK: Layouts

    /// Original single tile (black background style).
    private var classicLayout: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("빠른 조절")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    slidersSection

                    Rectangle()
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 1)

                    Text("출력")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))

                    outputSection

                    if !batteryDevices.isEmpty {
                        Rectangle()
                            .fill(Color.white.opacity(0.08))
                            .frame(height: 1)
                        Text("블루투스 기기")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                        ForEach(batteryDevices) { device in
                            batteryRow(device)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Control Center modules (macOS 27 look)

    @AppStorage("controls.outputListExpanded") private var outputExpanded = true
    @AppStorage(QuickActions.enabledKey) private var showsQuickButtons = false

    /// "디스플레이" and "사운드" modules, each its own glass card like the
    /// system Control Center. Scrolls only if many monitors/outputs.
    private var controlCenter: some View {
        GeometryReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 10) {
                    displayModule
                    // Stretches to the bottom so both columns end together.
                    soundModule
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            // `.hidden` still shows the bar with a mouse, and it pushes the cards aside.
            .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Natural height of the modules (not the stretched one) so the
        // notch can size itself to fit without scrolling.
        .onPreferenceChange(ModuleHeightKey.self) { heights in
            let total = heights.values.reduce(0, +) + 10 * CGFloat(max(heights.count - 1, 0))
            if abs(total - reportedHeight) > 0.5 { reportedHeight = total }
        }
        .preference(key: ControlsNaturalHeightKey.self, value: reportedHeight)
    }

    @State private var reportedHeight: CGFloat = 0

    private func moduleTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
    }

    private var displayModule: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                moduleTitle("디스플레이")
                Spacer(minLength: 0)
                // No slider to stand beside with the lid closed.
                if !brightness.isAvailable { darkModeButton }
            }
            if brightness.isAvailable {
                HStack(spacing: 10) {
                    ThinSlider(
                        leadingIcon: "sun.min",
                        trailingIcon: "sun.max",
                        value: Binding(
                            get: { Double(brightness.brightness) },
                            set: { brightness.setBrightness(Float($0)) }
                        )
                    )
                    .modifier(WheelModifier(value: Binding(
                        get: { Double(brightness.brightness) },
                        set: { brightness.setBrightness(Float($0)) }
                    ), onFinish: nil, wheelStep: nil))
                    darkModeButton
                    if nightShift.isAvailable {
                        RoundModuleButton(
                            icon: "moon.fill",
                            active: nightShift.isEnabled,
                            activeTint: Color(nsColor: .systemOrange),
                            help: nightShift.isEnabled ? "나이트 시프트를 꺼요." : "나이트 시프트를 켜서 화면 색을 따뜻하게 바꿔요."
                        ) { nightShift.toggle() }
                    }
                }
            }
            ForEach(externals.displays) { display in
                let binding = Binding(
                    get: { externals.brightness[display.id] ?? 1 },
                    set: { externals.setBrightness($0, for: display.id) }
                )
                VStack(alignment: .leading, spacing: 6) {
                    Text(display.name)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                    ThinSlider(leadingIcon: "display", trailingIcon: nil, value: binding)
                        .modifier(WheelModifier(value: binding, onFinish: nil, wheelStep: nil))
                        .help([display.name, externals.method(for: display)].compactMap { $0 }.joined(separator: " · "))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ModuleHeightReader(id: "display"))
        .ccModule(radius: cardRadius)
    }

    private var volumeBinding: Binding<Double> {
        Binding(
            get: { Double(volume.isMuted ? 0 : volume.volume) },
            set: { newValue in
                if volume.isMuted, newValue > 0 { volume.setMuted(false) }
                volume.setVolume(Float(newValue))
            }
        )
    }

    private var microphoneHelp: String {
        guard microphone.isMuted else { return "연결된 마이크를 모두 꺼요." }
        guard let name = microphone.stillOn.first else { return "마이크를 다시 켜요." }
        return "마이크를 다시 켜요. 끌 수 없어서 켜져 있는 마이크: \(name)"
    }

    @ViewBuilder
    private var darkModeButton: some View {
        if showsQuickButtons, quickActions.canSwitchDark {
            RoundModuleButton(
                icon: "circle.lefthalf.filled",
                active: quickActions.isDark,
                // Black in dark mode, white in light mode.
                colors: quickActions.isDark ? (.white, .black) : (.black, .white),
                help: quickActions.isDark ? "라이트 모드로 바꿔요." : "다크 모드로 바꿔요."
            ) { quickActions.toggleDark() }
        }
    }

    private var soundModule: some View {
        VStack(alignment: .leading, spacing: 10) {
            moduleTitle("사운드")
            HStack(spacing: 10) {
                ThinSlider(
                    leadingIcon: volumeIcon,
                    leadingAction: { volume.toggleMute() },
                    leadingHelp: volume.isMuted ? "소리를 다시 켜요." : "소리를 꺼요.",
                    trailingIcon: "speaker.wave.3.fill",
                    value: volumeBinding,
                    onFinish: { VolumeFeedback.play() }
                )
                .modifier(WheelModifier(value: volumeBinding, onFinish: { VolumeFeedback.play() }, wheelStep: { direction in
                    // Like the keyboard volume keys: 16 notches, a tick per step.
                    let steps: Float = 16
                    let current = volume.isMuted ? 0 : volume.volume
                    let target = min(max(((current * steps).rounded() + Float(direction)) / steps, 0), 1)
                    if volume.isMuted, target > 0 { volume.setMuted(false) }
                    volume.setVolume(target)
                    VolumeFeedback.play()
                }))
                .disabled(!volume.hasOutputDevice)
                if showsQuickButtons {
                    RoundModuleButton(
                        icon: microphone.isMuted ? "mic.slash.fill" : "mic.fill",
                        active: microphone.isMuted,
                        activeTint: Color(nsColor: .systemRed),
                        help: microphoneHelp
                    ) { microphone.toggle() }
                }
                RoundModuleButton(
                    icon: "airplayaudio",
                    active: outputExpanded,
                    help: outputExpanded ? "출력 기기 목록을 접어요." : "소리를 재생할 기기를 골라요."
                ) {
                    // Same motion as the notch's own height, so they move as one.
                    withAnimation(SettingsMotion.resize) { outputExpanded.toggle() }
                }
            }
            if outputExpanded {
                VStack(spacing: 2) {
                    ForEach(output.devices) { device in deviceRow(device) }
                    if output.devices.isEmpty {
                        Text("출력 장치 없음")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .background(ModuleHeightReader(id: "sound"))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ccModule(radius: cardRadius)
    }

    private var verticalWidgetLayout: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: DS.cardSpacing) {
                VStack(alignment: .leading, spacing: 12) {
                    DS.cardTitle("빠른 조절")
                    slidersSection
                }
                .padding(DS.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard()

                VStack(alignment: .leading, spacing: 8) {
                    DS.cardTitle("출력")
                    outputSection
                }
                .padding(DS.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard()

                if !batteryWidgetRows.isEmpty {
                    batteryWidget(fill: false)
                }
            }
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var slidersSection: some View {
        sliderRow(
            title: "음량", icon: volumeIcon,
            value: Binding(
                get: { Double(volume.isMuted ? 0 : volume.volume) },
                set: { newValue in
                    if volume.isMuted, newValue > 0 { volume.setMuted(false) }
                    volume.setVolume(Float(newValue))
                }
            ),
            iconAction: { volume.toggleMute() },
            iconHelp: volume.isMuted ? "소리를 다시 켜요." : "소리를 꺼요.",
            onFinish: { VolumeFeedback.play() },
            wheelStep: { direction in
                // Like the keyboard volume keys: 16 notches, a tick per step.
                let steps: Float = 16
                let current = volume.isMuted ? 0 : volume.volume
                let target = min(max(((current * steps).rounded() + Float(direction)) / steps, 0), 1)
                if volume.isMuted, target > 0 { volume.setMuted(false) }
                volume.setVolume(target)
                VolumeFeedback.play()
            }
        )
        .disabled(!volume.hasOutputDevice)

        if brightness.isAvailable {
            if !horizontal, !externals.displays.isEmpty { caption("내장 디스플레이") }
            sliderRow(
                title: "밝기", icon: "sun.max.fill",
                iconTint: nightShift.isEnabled ? Color(red: 1.0, green: 0.62, blue: 0.23) : nil,
                value: Binding(
                    get: { Double(brightness.brightness) },
                    set: { brightness.setBrightness(Float($0)) }
                ),
                iconAction: nightShift.isAvailable ? { nightShift.toggle() } : nil,
                iconHelp: nightShift.isAvailable
                    ? (nightShift.isEnabled ? "나이트 시프트를 꺼요." : "나이트 시프트를 켜서 화면 색을 따뜻하게 바꿔요.")
                    : "밝기"
            )
        } else {
            Text("이 Mac에서는 밝기 조절을 지원하지 않아요")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))
        }

        externalDisplaysSection
    }

    private var outputSection: some View {
        VStack(spacing: 2) {
            ForEach(output.devices) { device in
                deviceRow(device)
            }
            if output.devices.isEmpty {
                Text("출력 장치 없음")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Battery widget (Notification Center look)

    private struct BatteryWidgetRow: Identifiable {
        let id: String
        let icon: String
        let name: String
        let detail: String?
        let percent: Int
        let charging: Bool
    }

    private var batteryWidgetRows: [BatteryWidgetRow] {
        var rows: [BatteryWidgetRow] = []
        if macBattery.hasBattery {
            rows.append(BatteryWidgetRow(
                id: "mac", icon: "laptopcomputer",
                name: Host.current().localizedName ?? "Mac", detail: nil,
                percent: macBattery.percentage,
                charging: macBattery.isCharging || macBattery.isCharged))
        }
        for device in batteryDevices {
            let main = device.levels.filter { $0.label != "케이스" }
            let percent = (main.isEmpty ? device.levels : main).map(\.percent).min() ?? 0
            let detail = device.levels.count > 1 ? device.summary : nil
            rows.append(BatteryWidgetRow(id: device.id, icon: device.symbolName, name: device.name,
                                         detail: detail, percent: percent, charging: false))
        }
        return rows
    }

    private func batteryWidget(fill: Bool) -> some View {
        let rows = batteryWidgetRows
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Rectangle()
                        .fill(Color.white.opacity(0.14))
                        .frame(height: 0.5)
                        .padding(.leading, 30)
                }
                HStack(spacing: 8) {
                    Image(systemName: row.icon)
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.name)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let detail = row.detail {
                            Text(detail)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.5))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Text("\(row.percent)%")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                    WidgetBatteryGlyph(percent: row.percent, charging: row.charging)
                }
                .frame(minHeight: 38)
            }
        }
        .padding(.horizontal, DS.cardPadding)
        .padding(.vertical, 4)
        .frame(maxHeight: fill ? .infinity : nil, alignment: .top)
        .glassCard()
    }

    // MARK: Bluetooth batteries

    private var batteryDevices: [BluetoothBatteryDevice] {
        bluetooth.devices.filter { !$0.levels.isEmpty }
    }

    private func batteryRow(_ device: BluetoothBatteryDevice) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: device.symbolName)
                    .font(.system(size: 11))
                    .frame(width: 16)
                Text(device.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(.white.opacity(0.85))
            HStack(spacing: 8) {
                ForEach(device.levels, id: \.label) { level in
                    HStack(spacing: 3) {
                        Image(systemName: Self.batterySymbol(level.percent))
                            .foregroundStyle(level.percent <= 20 ? Color.orange : Color.white.opacity(0.6))
                        Text("\(level.label) \(level.percent)%")
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .font(.system(size: 10).monospacedDigit())
            .padding(.leading, 22)
        }
        .padding(.vertical, 2)
    }

    private static func batterySymbol(_ percent: Int) -> String {
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    // MARK: External displays

    @ViewBuilder
    private var externalDisplaysSection: some View {
        ForEach(externals.displays) { display in
            VStack(alignment: .leading, spacing: 4) {
                if !horizontal, let method = externals.method(for: display) {
                    caption("\(display.name) · \(method)")
                } else if !horizontal {
                    caption(display.name)
                }
                sliderRow(
                    title: externals.displays.count == 1 ? "외장 디스플레이" : display.name, icon: "display",
                    value: Binding(
                        get: { externals.brightness[display.id] ?? 1 },
                        set: { externals.setBrightness($0, for: display.id) }
                    ),
                    iconAction: nil,
                    iconHelp: display.kind != .ddc && !externals.betterDisplayRunning
                        ? "\(display.name) 밝기 (화면을 어둡게만 할 수 있어요)"
                        : "\(display.name) 밝기"
                )
                .help([display.name, externals.method(for: display)].compactMap { $0 }.joined(separator: " · "))
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.5))
            .lineLimit(1)
            .truncationMode(.tail)
    }

    /// Muted/0 → slashed speaker. Otherwise the current output's own icon
    /// when it's a headphone/AirPods model, else the usual speaker waves.
    private var volumeIcon: String {
        if volume.isMuted || volume.volume == 0 { return "speaker.slash.fill" }
        if let current = output.devices.first(where: { $0.id == output.currentID }) {
            let symbol = output.symbol(for: current)
            let isHeadphoneLike = symbol.contains("airpods") || symbol.contains("headphones")
            if isHeadphoneLike { return symbol }
        }
        if volume.volume < 0.34 { return "speaker.wave.1.fill" }
        if volume.volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    /// Control Center height (32 pt); slimmer as external monitors add rows
    /// so everything still fits without scrolling.
    private var sliderHeight: CGFloat {
        guard horizontal else { return 24 }
        switch externals.displays.count {
        case 0: return 32
        case 1: return 28
        default: return 24
        }
    }

    /// Control Center–style thick slider: icon and value inside the bar.
    /// Click/drag anywhere on the bar; the icon toggles (e.g. mute) when it
    /// has an action.
    private func sliderRow(
        title: String,
        icon: String,
        iconTint: Color? = nil,
        value: Binding<Double>,
        iconAction: (() -> Void)?,
        iconHelp: String,
        onFinish: (() -> Void)? = nil,
        wheelStep: ((Int) -> Void)? = nil
    ) -> some View {
        ThickSlider(
            title: nil,
            icon: icon,
            iconTint: iconTint,
            value: value,
            tint: Color.white.opacity(0.92),
            valueOnHover: horizontal,
            height: sliderHeight,
            iconAction: iconAction,
            iconHelp: iconHelp,
            onFinish: onFinish
        )
        .modifier(WheelModifier(value: value, onFinish: onFinish, wheelStep: wheelStep))
    }

    /// "왼 80% · 오 78%" (AirPods) or "85%" (single battery); the case is left out.
    private func batteryLine(for name: String) -> (text: String, low: Bool)? {
        guard let device = bluetooth.devices.first(where: { $0.name == name }) else { return nil }
        let levels = device.levels.filter { $0.label != "케이스" }
        guard !levels.isEmpty else { return nil }
        let text = levels.count == 1
            ? "\(levels[0].percent)%"
            : levels.map { level -> String in
                let short = level.label == "왼쪽" ? "왼" : (level.label == "오른쪽" ? "오" : level.label)
                return "\(short) \(level.percent)%"
            }.joined(separator: " · ")
        let low = (levels.map(\.percent).min() ?? 100) <= 20
        return (text, low)
    }

    private func deviceRow(_ device: AudioOutputDevice) -> some View {
        let selected = device.id == output.currentID
        return Button {
            output.select(device.id)
        } label: {
            HStack(spacing: 10) {
                // Control Center sound menu: the selected device's icon sits
                // in an accent-filled circle, the others in a quiet one.
                // macOS 27: active = white circle with an accent glyph.
                Image(systemName: output.symbol(for: device))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected ? Color(nsColor: .controlAccentColor) : Color.white.opacity(0.85))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(selected ? Color.white : Color.white.opacity(0.12)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(selected ? 1 : 0.8))
                        .lineLimit(1)
                    if let battery = batteryLine(for: device.name) {
                        Text(battery.text)
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(battery.low ? Color(nsColor: .systemOrange) : Color.white.opacity(0.55))
                    }
                }
                Spacer(minLength: 4)
            }
            .padding(.vertical, horizontal ? 4 : 3)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.notch)
    }
}

/// Stepped wheel when a step handler is given (volume), smooth otherwise.
private struct WheelModifier: ViewModifier {
    let value: Binding<Double>
    let onFinish: (() -> Void)?
    let wheelStep: ((Int) -> Void)?

    func body(content: Content) -> some View {
        if let wheelStep {
            content.scrollWheelSteps(wheelStep)
        } else {
            content.scrollWheelAdjusts(value, onEnd: onFinish)
        }
    }
}

private struct ThickSlider: View {
    let title: String?
    let icon: String
    /// Fixed icon color (e.g. orange sun while Night Shift is on).
    var iconTint: Color? = nil
    let value: Binding<Double>
    let tint: Color
    /// Control Center style: the number only while hovering or dragging.
    var valueOnHover = false
    var height: CGFloat = 24
    let iconAction: (() -> Void)?
    let iconHelp: String
    let onFinish: (() -> Void)?

    @State private var dragging = false
    @State private var hovering = false

    var body: some View {
        GeometryReader { geo in
            let v = min(max(value.wrappedValue, 0), 1)
            let fillWidth = v > 0 ? max(height, geo.size.width * v) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(tint.opacity(0.9))
                    .frame(width: fillWidth)
                    .opacity(v > 0 ? 1 : 0)
                // Labels over the empty track: white (icon is the mute button).
                labels(v, color: .white, interactive: true)
                // Same labels over the fill, in a color that contrasts with
                // the accent — clipped to exactly the filled part, so an icon
                // straddling the edge splits cleanly (like Control Center).
                labels(v, color: onFillColor, interactive: false)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: fillWidth)
                    }
                    .allowsHitTesting(false)
            }
            .frame(height: height)
            .clipShape(Capsule())
            .scaleEffect(y: dragging ? 1.08 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: dragging)
            .contentShape(Capsule())
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragging = true
                        value.wrappedValue = min(max(drag.location.x / geo.size.width, 0), 1)
                    }
                    .onEnded { _ in
                        dragging = false
                        onFinish?()
                    }
            )
        }
        .frame(height: height)
    }

    /// Dark labels on light accents (white, yellow…), white on dark ones.
    private var onFillColor: Color {
        guard let rgb = NSColor(tint).usingColorSpace(.sRGB) else { return .white }
        let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        return luminance > 0.6 ? Color.black.opacity(0.72) : .white
    }

    private func labels(_ v: Double, color: Color, interactive: Bool) -> some View {
        HStack(spacing: 0) {
            iconView(color: color, interactive: interactive)
                .frame(width: height + 6, height: height)
            if let title {
                Text(title)
                    .font(.system(size: height >= 30 ? 12.5 : 11, weight: .medium))
                    .foregroundStyle(color)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text("\(Int((v * 100).rounded()))%")
                .font(.system(size: height >= 30 ? 11.5 : 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(color.opacity(0.85))
                .padding(.trailing, 11)
                .opacity(!valueOnHover || hovering || dragging ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: hovering || dragging)
        }
        .frame(height: height)
    }

    @ViewBuilder
    private func iconView(color: Color, interactive: Bool) -> some View {
        let image = Image(systemName: icon)
            .font(.system(size: height >= 30 ? 13 : 11, weight: .semibold))
            .foregroundStyle(iconTint ?? color)
        if interactive, let iconAction {
            Button(action: iconAction) {
                image.frame(width: height + 6, height: height).contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .notchHelp(iconHelp)
        } else {
            image.notchHelp(iconHelp)
        }
    }
}

// MARK: - Control Center pieces

/// macOS 27 Control Center slider: thin white line on a faint track, icons
/// at the ends. Click/drag anywhere; thickens slightly while touched.
private struct ThinSlider: View {
    let leadingIcon: String
    var leadingAction: (() -> Void)? = nil
    var leadingHelp: String = ""
    let trailingIcon: String?
    let value: Binding<Double>
    var onFinish: (() -> Void)? = nil

    @State private var dragging = false
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            leading
            GeometryReader { geo in
                let v = min(max(value.wrappedValue, 0), 1)
                let thickness: CGFloat = dragging || hovering ? 6 : 4
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule().fill(Color.white)
                        .frame(width: max(thickness, geo.size.width * v))
                        .opacity(v > 0 ? 1 : 0)
                }
                .frame(height: thickness)
                .frame(maxHeight: .infinity)
                .animation(.easeOut(duration: 0.12), value: thickness)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            dragging = true
                            value.wrappedValue = min(max(drag.location.x / geo.size.width, 0), 1)
                        }
                        .onEnded { _ in
                            dragging = false
                            onFinish?()
                        }
                )
                .help("\(Int((v * 100).rounded()))%")
            }
            .frame(height: 22)
            if let trailingIcon {
                Image(systemName: trailingIcon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 18)
            }
        }
    }

    @ViewBuilder
    private var leading: some View {
        let image = Image(systemName: leadingIcon)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: 18, height: 22)
        if let leadingAction {
            Button(action: leadingAction) { image.contentShape(Rectangle()) }
                .buttonStyle(.notch)
                .notchHelp(leadingHelp)
        } else {
            image
        }
    }
}

/// Round module button: dark when off, white with a coloured glyph when on.
private struct RoundModuleButton: View {
    let icon: String
    let active: Bool
    var activeTint: Color = Color(nsColor: .controlAccentColor)
    /// Always these colours, whether active or not.
    var colors: (icon: Color, fill: Color)? = nil
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(colors?.icon ?? (active ? activeTint : .white))
                .frame(width: 34, height: 34)
                .background(Circle().fill(colors?.fill ?? (active ? Color.white : Color.white.opacity(0.14))))
                // Keeps a black button visible on the dark glass.
                .overlay(Circle().strokeBorder(Color.white.opacity(colors == nil ? 0 : 0.22), lineWidth: 0.8))
                .contentShape(Circle())
        }
        .buttonStyle(.notch)
        .notchHelp(help)
        .animation(.easeOut(duration: 0.15), value: active)
    }
}

// MARK: - Natural height (auto-sizing notch)

/// Natural (unstretched) height of each Control Center module.
private struct ModuleHeightKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

private struct ModuleHeightReader: View {
    let id: String
    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(key: ModuleHeightKey.self, value: [id: proxy.size.height])
        }
    }
}

/// Height the control column needs to show everything without scrolling.
struct ControlsNaturalHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
