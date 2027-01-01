import SwiftUI

/// One moment of a demo, drawn from the time alone: no state, no pictures of
/// the user's own windows or music.
struct FeatureDemoScene: View {
    static let size = CGSize(width: 264, height: 150)
    /// The middle of the camera.
    fileprivate static let middle: CGFloat = 132

    let demo: FeatureDemo
    let time: DemoTime

    var body: some View {
        switch demo {
        case .music: MusicScene(time: time)
        case .keys: KeysScene(time: time)
        case .quickButtons: QuickButtonsScene(time: time)
        case .downloads: DownloadScene(time: time)
        case .dock: DockScene(time: time)
        case .switcher: SwitcherScene(time: time)
        }
    }
}

// MARK: - Pieces

private func mix(_ from: CGFloat, _ to: CGFloat, _ part: CGFloat) -> CGFloat { from + (to - from) * part }

private struct Wallpaper: View {
    /// 1 is a dark desktop, 0 a light one.
    var dark: CGFloat = 1

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.62, green: 0.80, blue: 0.96), Color(red: 0.88, green: 0.79, blue: 0.95)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(colors: [Color(red: 0.17, green: 0.25, blue: 0.47), Color(red: 0.36, green: 0.23, blue: 0.48)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(dark)
        }
    }
}

/// The black shape at the top, from closed (0) to open (1).
private struct OpeningNotch: View {
    let open: CGFloat
    var width: CGFloat = 200
    var height: CGFloat = 104

    var body: some View {
        let w = mix(68, width, open), h = mix(13, height, open)
        NotchShape(topCornerRadius: mix(3, 6, open), bottomCornerRadius: mix(5, 16, open))
            .fill(Color.black)
            .frame(width: w, height: h)
            .position(x: FeatureDemoScene.middle, y: h / 2)
    }
}

/// The closed notch, grown to either side for a symbol and its value.
private struct WideNotch: View {
    let left: CGFloat
    let right: CGFloat

    var body: some View {
        let start = FeatureDemoScene.middle - 34 - left, end = FeatureDemoScene.middle + 34 + right
        NotchShape(topCornerRadius: 3, bottomCornerRadius: 7)
            .fill(Color.black)
            .frame(width: end - start, height: 19)
            .position(x: (start + end) / 2, y: 9.5)
    }
}

private struct PointerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(0, 0), (0, 13), (3.6, 9.8), (6.2, 15), (8.4, 14), (5.9, 9), (10.5, 9)]
        var path = Path()
        path.addLines(points.map { CGPoint(x: rect.minX + $0.0, y: rect.minY + $0.1) })
        path.closeSubpath()
        return path
    }
}

/// `place` is its tip.
private struct Pointer: View {
    let place: CGPoint
    var pressed: CGFloat = 0

    var body: some View {
        PointerShape()
            .fill(Color.white)
            .overlay(PointerShape().stroke(Color.black.opacity(0.8), lineWidth: 0.9))
            .frame(width: 11, height: 15)
            .scaleEffect(1 - 0.18 * pressed, anchor: .topLeading)
            .position(x: place.x + 5.5, y: place.y + 7.5)
    }
}

private struct Key<Label: View>: View {
    var width: CGFloat = 34
    let pressed: CGFloat
    @ViewBuilder let label: () -> Label

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        label()
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: width, height: 28)
            .background(shape.fill(Color(white: mix(0.2, 0.42, pressed))))
            .overlay(shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.35), radius: 0, y: mix(2.5, 0.5, pressed))
            .offset(y: 2 * pressed)
    }
}

private struct Bar: View {
    let value: CGFloat
    let width: CGFloat
    var height: CGFloat = 4
    var color = Color.white

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.22))
            Capsule().fill(color).frame(width: max(height, width * value))
        }
        .frame(width: width, height: height)
    }
}

/// Somebody's window, nobody's in particular.
private struct DemoWindow: View {
    enum Content { case video, text, chart }
    let content: Content
    var seconds: Double = 0

    var body: some View {
        GeometryReader { geo in
            let bar = max(geo.size.height * 0.13, 6)
            VStack(spacing: 0) {
                HStack(spacing: bar * 0.3) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.white.opacity(0.4)).frame(width: bar * 0.42) }
                    Spacer(minLength: 0)
                }
                .padding(.leading, bar * 0.45)
                .frame(height: bar)
                .background(Color(white: 0.26))
                inside
            }
        }
        .background(Color(white: 0.15))
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
    }

    @ViewBuilder
    private var inside: some View {
        switch content {
        case .video: VideoPicture(seconds: seconds)
        case .text: LinesPicture()
        case .chart: ChartPicture()
        }
    }
}

/// A sun going over hills: plainly a video that plays.
private struct VideoPicture: View {
    let seconds: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let part = CGFloat((seconds / 3.25).truncatingRemainder(dividingBy: 1))
            let sun = h * 0.3
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(red: 0.98, green: 0.55, blue: 0.38), Color(red: 0.99, green: 0.79, blue: 0.47)],
                               startPoint: .top, endPoint: .bottom)
                Circle().fill(Color.white.opacity(0.95))
                    .frame(width: sun, height: sun)
                    .position(x: mix(-sun, w + sun, part), y: h * (0.55 - 0.3 * sin(part * .pi)))
                Ellipse().fill(Color(red: 0.36, green: 0.28, blue: 0.5))
                    .frame(width: w * 0.95, height: h * 0.7)
                    .position(x: w * 0.25, y: h * 1.02)
                Ellipse().fill(Color(red: 0.27, green: 0.2, blue: 0.42))
                    .frame(width: w, height: h * 0.6)
                    .position(x: w * 0.8, y: h * 1.05)
            }
        }
        .clipped()
    }
}

private struct LinesPicture: View {
    private let widths: [CGFloat] = [0.5, 0.82, 0.74, 0.86, 0.6]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            VStack(alignment: .leading, spacing: h * 0.1) {
                ForEach(widths.indices, id: \.self) { index in
                    Capsule().fill(Color.white.opacity(index == 0 ? 0.75 : 0.32))
                        .frame(width: w * widths[index], height: h * 0.07)
                }
            }
            .padding(.leading, w * 0.08)
            .padding(.top, h * 0.12)
        }
    }
}

private struct ChartPicture: View {
    private let heights: [CGFloat] = [0.35, 0.55, 0.45, 0.75, 0.62]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            HStack(alignment: .bottom, spacing: w * 0.05) {
                ForEach(heights.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1.5).fill(Color(nsColor: .systemTeal).opacity(0.85))
                        .frame(width: w * 0.11, height: h * heights[index])
                }
            }
            .frame(width: w, height: h * 0.9, alignment: .bottom)
        }
    }
}

// MARK: - 음악

private struct MusicScene: View {
    let time: DemoTime

    var body: some View {
        let open = time.during(0.9, 5.7, fade: 0.4)
        let inside = time.during(1.2, 5.3, fade: 0.25)
        let next = time.seconds >= 3.2
        let place = time.path([(0, CGPoint(x: 212, y: 118)), (0.9, CGPoint(x: 138, y: 8)), (3.0, CGPoint(x: 199, y: 75)),
                               (4.5, CGPoint(x: 199, y: 75)), (5.2, CGPoint(x: 212, y: 118))])
        ZStack(alignment: .topLeading) {
            Wallpaper()
            OpeningNotch(open: open, width: 212, height: 106)
            MusicCard(title: next ? "다음 곡" : "좋아하는 노래", next: next,
                      progress: next ? CGFloat(time.seconds - 3.2) * 0.03 : 0.34 + CGFloat(time.seconds) * 0.03,
                      pressed: time.press(3.2))
                .position(x: FeatureDemoScene.middle, y: 60)
                .opacity(inside)
            Pointer(place: place, pressed: time.press(3.2))
        }
    }
}

private struct MusicCard: View {
    let title: String
    let next: Bool
    let progress: CGFloat
    let pressed: CGFloat

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill((next ? Color(nsColor: .systemTeal) : Color(nsColor: .systemPink)).gradient)
                Image(systemName: "music.note").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                Bar(value: progress, width: 104, height: 3)
                HStack(spacing: 20) {
                    Image(systemName: "backward.fill")
                    Image(systemName: "pause.fill").font(.system(size: 13))
                    Image(systemName: "forward.fill").scaleEffect(1 - 0.25 * pressed)
                }
                .font(.system(size: 10))
                .foregroundStyle(.white)
                .frame(width: 104)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.13)))
    }
}

// MARK: - 볼륨·밝기

private struct KeysScene: View {
    let time: DemoTime

    private var volume: CGFloat { 0.25 + 0.2 * (time.ramp(0.6, 0.75) + time.ramp(1.3, 1.45) + time.ramp(2.0, 2.15)) }
    private var brightness: CGFloat { 0.3 + 0.2 * (time.ramp(3.3, 3.45) + time.ramp(4.0, 4.15) + time.ramp(4.7, 4.85)) }

    var body: some View {
        let grown = time.during(0.45, 6.0, fade: 0.3), shown = time.during(0.65, 5.75, fade: 0.2)
        let second = time.seconds >= 3.2
        let value = second ? brightness : volume
        let dim = 0.42 * (1 - (brightness - 0.3) / 0.6 * (1 - time.ramp(6.0, 6.4)))
        ZStack(alignment: .topLeading) {
            Wallpaper()
            Color.black.opacity(dim)
            WideNotch(left: 28 * grown, right: 62 * grown)
            Image(systemName: symbol(second, value))
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 18)
                .position(x: 86, y: 9)
                .opacity(shown)
            Bar(value: value, width: 46)
                .position(x: 196, y: 9)
                .opacity(shown)
            HStack(spacing: 12) {
                Key(pressed: time.press(3.3) + time.press(4.0) + time.press(4.7)) { Image(systemName: "sun.max.fill") }
                Key(pressed: time.press(0.6) + time.press(1.3) + time.press(2.0)) { Image(systemName: "speaker.wave.3.fill") }
            }
            .position(x: FeatureDemoScene.middle, y: 98)
        }
    }

    private func symbol(_ isBrightness: Bool, _ value: CGFloat) -> String {
        if isBrightness { return value < 0.35 ? "sun.min.fill" : "sun.max.fill" }
        return value < 0.34 ? "speaker.wave.1.fill" : value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
}

// MARK: - 빠른 버튼

private struct QuickButtonsScene: View {
    let time: DemoTime

    var body: some View {
        // The notch closes behind the locked screen.
        let open = time.during(0.1, 5.6, fade: 0.4)
        let inside = time.during(0.4, 5.5, fade: 0.25)
        let dark = time.ramp(1.6, 1.95) * (1 - time.ramp(6.0, 6.4))
        let muted = time.seconds >= 3.0
        let locked = time.during(4.5, 6.0, fade: 0.3)
        let place = time.path([(0, CGPoint(x: 226, y: 128)), (1.3, CGPoint(x: 112, y: 63)), (2.8, CGPoint(x: 216, y: 63)),
                               (4.2, CGPoint(x: 199, y: 15)), (5.0, CGPoint(x: 199, y: 15)), (5.7, CGPoint(x: 226, y: 128))])
        ZStack(alignment: .topLeading) {
            Wallpaper(dark: dark)
            OpeningNotch(open: open, width: 226, height: 100)
            HStack(spacing: 8) {
                Image(systemName: "lock").scaleEffect(1 - 0.25 * time.press(4.4))
                Image(systemName: "gearshape")
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.75))
            .position(x: 207, y: 13)
            .opacity(inside)
            HStack(spacing: 7) {
                ControlCard(name: "디스플레이", symbol: "circle.lefthalf.filled", value: 0.7, active: false, pressed: time.press(1.6))
                ControlCard(name: "사운드", symbol: muted ? "mic.slash.fill" : "mic.fill", value: 0.5, active: muted, pressed: time.press(3.0))
            }
            .position(x: FeatureDemoScene.middle, y: 58)
            .opacity(inside)
            LockedScreen().opacity(locked)
            Pointer(place: place, pressed: time.press(1.6) + time.press(3.0) + time.press(4.4)).opacity(1 - locked)
        }
    }
}

private struct ControlCard: View {
    let name: String
    let symbol: String
    let value: CGFloat
    /// The microphone is off.
    let active: Bool
    let pressed: CGFloat

    var body: some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 8) {
                Text(name).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                Bar(value: value, width: 50, height: 5)
            }
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(active ? Color(nsColor: .systemRed) : Color.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(active ? 1 : 0.16)))
                .scaleEffect(1 - 0.15 * pressed)
        }
        .padding(.horizontal, 8)
        .frame(height: 50)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.13)))
    }
}

private struct LockedScreen: View {
    var body: some View {
        ZStack {
            Wallpaper()
            Color.black.opacity(0.35)
            VStack(spacing: 7) {
                Image(systemName: "lock.fill").font(.system(size: 22, weight: .medium))
                Text("화면 잠김").font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.white)
        }
    }
}

// MARK: - 다운로드

private struct DownloadScene: View {
    let time: DemoTime

    var body: some View {
        let part = CGFloat(min(max((time.seconds - 0.7) / 3.0, 0), 1))
        let done = time.seconds >= 3.9
        let grown = time.during(0.45, 5.7, fade: 0.3), shown = time.during(0.65, 5.45, fade: 0.2)
        ZStack(alignment: .topLeading) {
            Wallpaper()
            WideNotch(left: 28 * grown, right: 46 * grown)
            Group {
                if done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color(nsColor: .systemGreen))
                        .position(x: 86, y: 9)
                        .opacity(time.ramp(3.95, 4.2))
                    Text("사진.zip")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.white)
                        .fixedSize()
                        .position(x: 189, y: 9)
                        .opacity(time.ramp(3.95, 4.2))
                } else {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color(nsColor: .systemBlue))
                        .position(x: 86, y: 9)
                    HStack(spacing: 4) {
                        ZStack {
                            Circle().stroke(Color.white.opacity(0.22), lineWidth: 1.8)
                            Circle().trim(from: 0, to: max(0.03, part))
                                .stroke(Color(nsColor: .systemBlue), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 9, height: 9)
                        Text("\(Int(part * 100))%")
                            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(width: 24, alignment: .leading)
                    }
                    .position(x: 189, y: 9)
                }
            }
            .opacity(shown)
            FallingFile(time: time)
        }
    }
}

/// Files dropping into the folder while it downloads.
private struct FallingFile: View {
    let time: DemoTime

    var body: some View {
        let fall = CGFloat(((time.seconds - 0.7) / 0.75).truncatingRemainder(dividingBy: 1))
        let falling = time.seconds > 0.7 && time.seconds < 3.7
        ZStack(alignment: .topLeading) {
            Image(systemName: "doc.fill")
                .font(.system(size: 18))
                .foregroundStyle(.white)
                .position(x: FeatureDemoScene.middle, y: mix(46, 88, fall))
                .opacity(falling ? Double(min(fall * 4, 1) * min((1 - fall) * 4, 1)) : 0)
            Image(systemName: "folder.fill")
                .font(.system(size: 46))
                .foregroundStyle(Color(nsColor: .systemBlue).gradient)
                .position(x: FeatureDemoScene.middle, y: 106)
        }
    }
}

// MARK: - Dock

private struct DockScene: View {
    let time: DemoTime
    private let apps: [(symbol: String, color: NSColor)] = [
        ("folder.fill", .systemBlue), ("play.rectangle.fill", .systemOrange), ("envelope.fill", .systemTeal),
        ("calendar", .systemRed), ("gearshape.fill", .systemGray),
    ]

    var body: some View {
        let open = time.during(1.2, 3.9, fade: 0.22)
        let pointed = time.during(0.9, 3.0, fade: 0.2)
        let front = time.during(3.75, 6.1, fade: 0.3)
        let place = time.path([(0, CGPoint(x: 222, y: 70)), (1.0, CGPoint(x: 107, y: 130)), (3.1, CGPoint(x: 78, y: 78)),
                               (5.5, CGPoint(x: 78, y: 78)), (6.3, CGPoint(x: 222, y: 70))])
        ZStack(alignment: .topLeading) {
            Wallpaper()
            DemoWindow(content: .video, seconds: time.seconds)
                .frame(width: 138, height: 88)
                .scaleEffect(mix(0.55, 1, front))
                .position(x: FeatureDemoScene.middle, y: 64)
                .opacity(front)
            HStack(spacing: 6) {
                ForEach(apps.indices, id: \.self) { index in
                    Image(systemName: apps[index].symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 21, height: 21)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: apps[index].color).gradient))
                        .brightness(index == 1 ? 0.12 * pointed : 0)
                }
            }
            .padding(5)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.25)))
            .position(x: FeatureDemoScene.middle, y: 130)
            popup
                .scaleEffect(mix(0.9, 1, open), anchor: .bottom)
                .position(x: 107, y: 72)
                .opacity(open)
            Pointer(place: place, pressed: time.press(3.5))
        }
    }

    private var popup: some View {
        let chosen = time.ramp(2.8, 3.0)
        return HStack(spacing: 4) {
            DemoWindow(content: .video, seconds: time.seconds)
                .frame(width: 72, height: 46)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.22 * chosen)))
            DemoWindow(content: .text)
                .frame(width: 72, height: 46)
                .padding(4)
        }
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(white: 0.1).opacity(0.88)))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(0.2), lineWidth: 0.8))
    }
}

// MARK: - ⌘Tab

private struct SwitcherScene: View {
    let time: DemoTime

    private struct Place {
        let piled: CGPoint
        let spread: CGPoint
        let content: DemoWindow.Content
    }

    /// The window in use, the one before it, and another.
    private let places = [
        Place(piled: CGPoint(x: 126, y: 68), spread: CGPoint(x: 48, y: 58), content: .text),
        Place(piled: CGPoint(x: 152, y: 60), spread: CGPoint(x: 132, y: 58), content: .chart),
        Place(piled: CGPoint(x: 106, y: 56), spread: CGPoint(x: 216, y: 58), content: .video),
    ]

    var body: some View {
        let spread = time.during(0.7, 4.3, fade: 0.4)
        let selected = time.seconds < 2.2 ? 1 : 2
        let whole = time.ramp(0, 0.2) * (1 - time.ramp(5.7, 5.95))
        ZStack(alignment: .topLeading) {
            Wallpaper()
            Color.black.opacity(0.4 * spread)
            ForEach(places.indices, id: \.self) { index in
                tile(index, spread: spread, picked: index == selected)
                    .zIndex(depth(index, picked: index == selected))
                    .opacity(whole)
            }
            HStack(spacing: 8) {
                Key(pressed: time.during(0.3, 4.1, fade: 0.12)) { Text("⌘") }
                Key(width: 46, pressed: time.press(0.65) + time.press(2.2)) { Text("Tab") }
            }
            .position(x: FeatureDemoScene.middle, y: 126)
            .zIndex(5)
        }
    }

    /// The chosen one comes to the front of the pile.
    private func depth(_ index: Int, picked: Bool) -> Double {
        if time.seconds > 1, picked { return 4 }
        return Double(places.count - index)
    }

    private func tile(_ index: Int, spread: CGFloat, picked: Bool) -> some View {
        let place = places[index]
        let x = mix(place.piled.x, place.spread.x, spread), y = mix(place.piled.y, place.spread.y, spread)
        let width = mix(112, picked ? 78 : 70, spread)
        let dim = picked ? 0 : 0.28 * spread
        return DemoWindow(content: place.content, seconds: time.seconds)
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.black.opacity(dim)))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .controlAccentColor), lineWidth: 2)
                    .padding(-3.5)
                    .opacity(picked ? spread : 0)
            }
            .frame(width: width, height: width * 0.64)
            .shadow(color: .black.opacity(0.4), radius: picked ? 9 : 4, y: picked ? 5 : 2)
            .position(x: x, y: y)
    }
}
