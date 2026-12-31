import AppKit
import SwiftUI

// MARK: - Marquee text

/// Single-line text that scrolls horizontally (with a dwell pause) only when it
/// overflows its container; fades at the clip edges.
struct MediaMarqueeText: View {
    let text: String
    var font: Font = .system(size: 13, weight: .semibold)
    var color: Color = .white
    var height: CGFloat = 18

    @State private var textWidth: CGFloat = 0
    @State private var began = Date()

    private let gap: CGFloat = 28
    private let speed: CGFloat = 28 // points per second
    private let dwell: TimeInterval = 2

    var body: some View {
        GeometryReader { geo in
            let overflow = textWidth > geo.size.width + 1
            Group {
                if overflow {
                    // As often as the display draws: 30 times a second looked jerky.
                    TimelineView(.animation) { timeline in
                        scrollingContent(at: timeline.date)
                    }
                    .mask(edgeFade)
                } else {
                    label
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            .clipped()
        }
        .frame(height: height)
        .background(measurer)
        .onChange(of: text) {
            began = Date()
        }
    }

    private func scrollingContent(at date: Date) -> some View {
        let total = textWidth + gap
        let scrollDuration = Double(total / speed)
        let period = dwell + scrollDuration
        let phase = date.timeIntervalSince(began)
            .truncatingRemainder(dividingBy: period)
        let offset: CGFloat = phase < dwell || phase < 0
            ? 0
            : -CGFloat(phase - dwell) * speed
        return HStack(spacing: gap) {
            label
            label
        }
        .offset(x: max(offset, -total))
        .fixedSize()
    }

    private var label: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
    }

    private var edgeFade: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.04),
                .init(color: .black, location: 0.94),
                .init(color: .clear, location: 1),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private var measurer: some View {
        label
            .hidden()
            .fixedSize()
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: MediaTextWidthPreferenceKey.self,
                        value: proxy.size.width
                    )
                }
            )
            .onPreferenceChange(MediaTextWidthPreferenceKey.self) { width in
                textWidth = width
            }
            .frame(width: 0, height: 0)
            .clipped()
    }
}

private struct MediaTextWidthPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Seek bar

/// Draggable progress bar with elapsed / remaining labels. Position is
/// extrapolated client-side from (elapsed, timestamp, rate) — no polling.
struct MediaSeekBar: View {
    let playback: MediaPlaybackState
    let tint: Color
    let onSeek: (TimeInterval) -> Void
    var compact = false
    /// Expanded "Now Playing": thicker bar, readable times.
    var large = false

    private func timesRow(_ elapsed: TimeInterval, _ duration: TimeInterval) -> some View {
        HStack {
            Text(MediaPlaybackState.formatTime(elapsed))
            Spacer()
            if duration > 0 {
                Text("-" + MediaPlaybackState.formatTime(max(duration - elapsed, 0)))
            }
        }
        .font(.system(size: large ? 11 : 9.5, weight: .medium).monospacedDigit())
    }

    @State private var isScrubbing = false
    @State private var scrubFraction: Double = 0
    @State private var hovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: playback.isPlaying ? 0.5 : 3600)) { timeline in
            let duration = playback.duration
            let elapsed = playback.extrapolatedElapsed(at: timeline.date)
            let fraction: Double = {
                guard duration > 0 else { return 0 }
                return isScrubbing ? scrubFraction : min(max(elapsed / duration, 0), 1)
            }()
            let shownElapsed = isScrubbing ? scrubFraction * duration : elapsed

            VStack(spacing: large ? 5 : 3) {
                GeometryReader { geo in
                    let barHeight: CGFloat = (hovering || isScrubbing) ? (large ? 9 : 7) : (compact ? 2 : (large ? 6 : 4.5))
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.16))
                        if duration > 0 {
                            Capsule()
                                .fill(tint)
                                .frame(width: max(barHeight, geo.size.width * fraction))
                        }
                    }
                    .frame(height: barHeight)
                    .frame(height: geo.size.height) // vertical centering
                    .animation(.easeOut(duration: 0.15), value: barHeight)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard duration > 0 else { return }
                                isScrubbing = true
                                scrubFraction = min(max(value.location.x / geo.size.width, 0), 1)
                            }
                            .onEnded { _ in
                                guard duration > 0 else { return }
                                onSeek(scrubFraction * duration)
                                isScrubbing = false
                            }
                    )
                }
                .frame(height: 12)
                .onHover { hovering = $0 }
                .help("\(MediaPlaybackState.formatTime(shownElapsed)) / \(MediaPlaybackState.formatTime(duration))")
                // Compact: times float under the bar's two ends while
                // hovering/scrubbing — an overlay, so it takes no space and
                // sits beside (not on) the centred transport buttons.
                .overlay(alignment: .bottom) {
                    if compact {
                        timesRow(shownElapsed, duration)
                            .foregroundStyle(.white.opacity(0.65))
                            .offset(y: 14)
                            .opacity(hovering || isScrubbing ? 1 : 0)
                            .animation(.easeOut(duration: 0.15), value: hovering || isScrubbing)
                            .allowsHitTesting(false)
                    }
                }

                if !compact {
                    timesRow(shownElapsed, duration)
                        .foregroundStyle(.white.opacity(large ? 0.55 : 0.4))
                }
            }
        }
    }
}

// MARK: - Compact card (single-screen notch)

/// Small now-playing card: artwork (click → bring the playing app forward),
/// one-line title, progress bar, play/pause.
struct CompactMediaCard: View {
    /// Shared with `ExpandedMediaCard` so the cover and card grow into it.
    var namespace: Namespace.ID? = nil
    /// Cover click. Without it the cover opens the playing app/tab.
    var onExpand: (() -> Void)? = nil

    @Environment(\.notchCardRadius) private var cardRadius
    @ObservedObject private var manager = MusicManager.shared

    init(namespace: Namespace.ID? = nil, onExpand: (() -> Void)? = nil) {
        self.namespace = namespace
        self.onExpand = onExpand
    }

    var body: some View {
        if let playback = manager.playback, playback.hasContent {
            VStack(alignment: .leading, spacing: 6) {
                // Title + artist
                VStack(alignment: .leading, spacing: 1) {
                    MediaMarqueeText(
                        text: playback.title.isEmpty ? playback.artist : playback.title,
                        font: .system(size: 15, weight: .semibold),
                        color: .white,
                        height: 19
                    )
                    if !playback.artist.isEmpty, !playback.title.isEmpty {
                        Text(playback.artist)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                }

                // Artwork at its own aspect ratio (16:9 video, 1:1 album),
                // as large as the remaining height allows.
                Button {
                    if let onExpand { onExpand() } else { activateMediaSource(playback) }
                } label: {
                    artwork(playback)
                }
                .buttonStyle(.notch)
                .notchHelp(onExpand == nil ? "재생 중인 앱으로 이동해요." : "재생 카드를 크게 펼쳐요.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(-1)

                MediaSeekBar(
                    playback: playback,
                    tint: .white.opacity(0.85),
                    onSeek: { manager.seek(to: $0) },
                    compact: true
                )

                HStack(spacing: 22) {
                    Button { manager.previousTrack() } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.notch)
                    .notchHelp("이전 곡으로 이동해요.")
                    Button {
                        manager.togglePlayPause()
                    } label: {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 32, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.notch)
                    .notchHelp(playback.isPlaying ? "재생을 잠시 멈춰요." : "다시 재생해요.")
                    Button { manager.nextTrack() } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.notch)
                    .notchHelp("다음 곡으로 이동해요.")
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                // Cover colour washed over glass (same glass as the right card).
                let tint = playback.artworkImage == nil ? Color.clear : manager.artworkTint
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.34), tint.opacity(0.08)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .ccModule(radius: cardRadius)
            .matched("media.card", in: namespace)
        } else {
            idleCard
        }
    }

    /// Nothing loaded: same layout, empty cover and dimmed controls.
    private var idleCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("재생 중이 아님")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(height: 19)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .aspectRatio(1, contentMode: .fit)
                .overlay(Image(systemName: "music.note")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.white.opacity(0.3)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(-1)
            Capsule().fill(Color.white.opacity(0.12))
                .frame(height: 2)
                .padding(.vertical, 5)
            HStack(spacing: 22) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 26, height: 26)
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 32, height: 26)
                Image(systemName: "forward.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 26, height: 26)
            }
            .foregroundStyle(.white.opacity(0.3))
            .frame(maxWidth: .infinity)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ccModule(radius: cardRadius)
    }

    private func artwork(_ playback: MediaPlaybackState) -> some View {
        Group {
            if let image = playback.artworkImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(Image(systemName: playback.coverSymbol)
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.white.opacity(0.35)))
            }
        }
        .matched("media.artwork", in: namespace)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(playback.isPlaying ? 1 : 0.8)
        .animation(.easeInOut(duration: 0.25), value: playback.isPlaying)
    }
}

/// Brings the playing app forward — for browsers, straight to the tab.
@MainActor
func activateMediaSource(_ playback: MediaPlaybackState) {
    guard let bundleID = playback.bundleIdentifier else { return }
    if BrowserTab.focus(bundle: bundleID, title: playback.title) { return }
    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
        app.activate(options: [])
    } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

private extension View {
    @ViewBuilder
    func matched(_ id: String, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedGeometryEffect(id: id, in: namespace)
        } else {
            self
        }
    }
}

// MARK: - Expanded Now Playing

/// Control Center–style detail view, opened by clicking the cover in the
/// compact card: the other cards step aside and the cover gets most of the
/// height. Click the cover again to go back.
struct ExpandedMediaCard: View {
    let namespace: Namespace.ID
    let onCollapse: () -> Void

    @Environment(\.notchCardRadius) private var cardRadius
    @ObservedObject private var manager = MusicManager.shared

    init(namespace: Namespace.ID, onCollapse: @escaping () -> Void) {
        self.namespace = namespace
        self.onCollapse = onCollapse
    }

    var body: some View {
        if let playback = manager.playback, playback.hasContent {
            GeometryReader { geo in
                let inset: CGFloat = 16
                let image = playback.artworkImage
                // Square for albums, 16:9 for video thumbnails — sized from
                // the image itself so the text column gets a stable width.
                let aspect: CGFloat = image.map { max(0.5, min(2.4, $0.size.width / max($0.size.height, 1))) } ?? 1
                let maxSide = max(0, geo.size.height - inset * 2)
                let artWidth = min(maxSide * aspect, geo.size.width * 0.52)
                let artHeight = artWidth / aspect

                HStack(alignment: .center, spacing: 20) {
                    Button(action: onCollapse) {
                        artwork(image, symbol: playback.coverSymbol, playing: playback.isPlaying)
                            .frame(width: artWidth, height: artHeight)
                    }
                    .buttonStyle(.notch)
                    .notchHelp("재생 카드를 작게 접어요.")

                    VStack(alignment: .leading, spacing: 0) {
                        header(playback)
                        Spacer(minLength: 10)
                        transport(playback)
                        Spacer(minLength: 10)
                        MediaSeekBar(
                            playback: playback,
                            tint: .white.opacity(0.9),
                            onSeek: { manager.seek(to: $0) },
                            large: true
                        )
                    }
                    .frame(maxWidth: .infinity, maxHeight: artHeight < 120 ? .infinity : artHeight)
                }
                .padding(inset)
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .background {
                let tint = playback.artworkImage == nil ? Color.clear : manager.artworkTint
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.38), tint.opacity(0.10)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .ccModule(radius: cardRadius)
            .matchedGeometryEffect(id: "media.card", in: namespace)
        }
    }

    private func artwork(_ image: NSImage?, symbol: String, playing: Bool) -> some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .overlay(Image(systemName: symbol)
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(.white.opacity(0.35)))
            }
        }
        .matchedGeometryEffect(id: "media.artwork", in: namespace)
        .opacity(playing ? 1 : 0.85)
        .animation(.easeInOut(duration: 0.25), value: playing)
    }

    private func header(_ playback: MediaPlaybackState) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                MediaMarqueeText(
                    text: playback.title.isEmpty ? playback.artist : playback.title,
                    font: .system(size: 17, weight: .semibold),
                    color: .white,
                    height: 22
                )
                if !playback.artist.isEmpty, !playback.title.isEmpty {
                    Text(playback.artist)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let icon = Self.appIcon(playback.bundleIdentifier) {
                Button { activateMediaSource(playback) } label: {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 20, height: 20)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.notch)
                .notchHelp("재생 중인 앱으로 이동해요.")
            }
        }
    }

    private func transport(_ playback: MediaPlaybackState) -> some View {
        HStack {
            Spacer(minLength: 0)
            Button { manager.previousTrack() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 44, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .notchHelp("이전 곡으로 이동해요.")
            Spacer(minLength: 0)
            Button { manager.togglePlayPause() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 48, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .notchHelp(playback.isPlaying ? "재생을 잠시 멈춰요." : "다시 재생해요.")
            Spacer(minLength: 0)
            Button { manager.nextTrack() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 44, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .notchHelp("다음 곡으로 이동해요.")
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white.opacity(0.92))
    }

    @MainActor private static var iconCache: [String: NSImage] = [:]

    @MainActor
    private static func appIcon(_ bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let cached = iconCache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        iconCache[bundleID] = icon
        return icon
    }
}
