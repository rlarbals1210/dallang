import AppKit
import SwiftUI

/// Settings → 기능: what a feature does, acted out in a few seconds beside the
/// window while the pointer rests on its row.
enum FeatureDemo {
    case music, keys, quickButtons, downloads, dock, switcher

    var caption: String {
        switch self {
        case .music: return "노치에 마우스를 올리면 재생 중인 음악이 보이고, 바로 조절할 수 있어요."
        case .keys: return "볼륨이나 밝기 키를 누르면 노치에 얼마나 바뀌었는지 보여요."
        case .quickButtons: return "노치를 열고 다크 모드, 마이크, 화면 잠금을 바로 눌러요."
        case .downloads: return "받는 동안 노치에 얼마나 왔는지 보이고, 다 받으면 알려줘요."
        case .dock: return "Dock 아이콘에 마우스를 올려 열린 창을 보고, 눌러서 바로 가요."
        case .switcher: return "⌘를 누른 채 Tab으로 창을 고르고, ⌘를 떼면 그 창으로 가요."
        }
    }

    /// Seconds until it starts over.
    var length: Double {
        switch self {
        case .music, .downloads, .switcher: return 6
        case .keys, .quickButtons, .dock: return 6.5
        }
    }

    /// The moment that says the most, shown still with "Reduce motion" on.
    var still: Double {
        switch self {
        case .music, .keys: return 2.2
        case .quickButtons: return 3.6
        case .downloads: return 2.8
        case .dock: return 2.6
        case .switcher: return 1.5
        }
    }
}

/// A moment of a demo.
struct DemoTime: Equatable {
    let seconds: Double

    /// 0 before, 1 after, gently in between.
    func ramp(_ from: Double, _ to: Double) -> CGFloat {
        let part = min(max((seconds - from) / (to - from), 0), 1)
        return CGFloat(part * part * (3 - 2 * part))
    }

    /// There from `start` to `end`, coming and going gently.
    func during(_ start: Double, _ end: Double, fade: Double = 0.35) -> CGFloat {
        ramp(start, start + fade) * (1 - ramp(end - fade, end))
    }

    /// A key or button, down for a moment.
    func press(_ at: Double) -> CGFloat { ramp(at - 0.1, at) * (1 - ramp(at + 0.06, at + 0.2)) }

    /// Along these places, each reached at its time.
    func path(_ stops: [(at: Double, place: CGPoint)]) -> CGPoint {
        guard var place = stops.first?.place else { return .zero }
        for (before, next) in zip(stops, stops.dropFirst()) {
            let part = ramp(max(before.at, next.at - 0.6), next.at)
            place.x += (next.place.x - before.place.x) * part
            place.y += (next.place.y - before.place.y) * part
        }
        return place
    }
}

enum FeatureDemoLayout {
    static let gap: CGFloat = 10

    /// Beside the window, level with the row. Without room on either side, under
    /// or over the row, which has to stay readable.
    static func frame(_ size: CGSize, row: CGRect, window: CGRect, screen: CGRect) -> CGRect {
        func inside(_ y: CGFloat) -> CGFloat { max(screen.minY, min(y, screen.maxY - size.height)) }
        let level = inside(row.midY - size.height / 2)
        if window.maxX + gap + size.width <= screen.maxX {
            return CGRect(origin: CGPoint(x: window.maxX + gap, y: level), size: size)
        }
        if window.minX - gap - size.width >= screen.minX {
            return CGRect(origin: CGPoint(x: window.minX - gap - size.width, y: level), size: size)
        }
        let under = row.minY - gap - size.height
        let y = under >= screen.minY ? under : inside(row.maxY + gap)
        return CGRect(origin: CGPoint(x: row.midX - size.width / 2, y: y), size: size)
    }
}

/// The card itself. Clicks go through it.
@MainActor
final class FeatureDemoCard {
    static let shared = FeatureDemoCard()

    private var panel: NSPanel?
    private var host: NSHostingView<FeatureDemoView>?
    /// The row under the pointer, and the one being shown.
    private var target: FeatureDemo?
    private var shown: FeatureDemo?
    private var waiting: Task<Void, Never>?
    private var endings: [NSObjectProtocol] = []
    private var scrolling: Any?

    private init() {}

    /// The pointer came to a row, or moved on it.
    func enter(_ demo: FeatureDemo, row: NSView) {
        guard target != demo else { return }
        target = demo
        waiting?.cancel()
        // Not for a pointer just passing by; the next row shows sooner.
        let wait = Duration.milliseconds(shown == nil ? 300 : 90)
        waiting = Task { [weak self, weak row] in
            do { try await Task.sleep(for: wait) } catch { return }
            guard let self, let row, self.target == demo else { return }
            self.show(demo, beside: row)
        }
    }

    func leave(_ demo: FeatureDemo) {
        guard target == demo else { return }
        target = nil
        waiting?.cancel()
        waiting = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            self?.hide()
        }
    }

    private func show(_ demo: FeatureDemo, beside row: NSView) {
        let visible = row.visibleRect.intersection(row.bounds)
        guard let window = row.window, window.isKeyWindow, !visible.isEmpty,
              let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let appearing = panel == nil
        let panel = self.panel ?? makePanel(demo, above: window)
        guard let host else { return }
        if !appearing { host.rootView = FeatureDemoView(demo: demo, began: Date()) }
        shown = demo
        host.layoutSubtreeIfNeeded()
        let frame = FeatureDemoLayout.frame(host.fittingSize, row: window.convertToScreen(row.convert(visible, to: nil)),
                                            window: window.frame, screen: screen)
        if appearing {
            panel.setFrame(frame, display: true)
            panel.alphaValue = 0
            window.addChildWindow(panel, ordered: .above) // moves with the settings
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = SettingsMotion.reduced ? 0 : 0.18
            panel.animator().alphaValue = 1
            if !appearing { panel.animator().setFrame(frame, display: true) }
        }
    }

    func hide() {
        target = nil
        shown = nil
        waiting?.cancel()
        for ending in endings { NotificationCenter.default.removeObserver(ending) }
        endings = []
        if let scrolling { NSEvent.removeMonitor(scrolling) }
        scrolling = nil
        guard let panel else { return }
        // A new card starts with a new panel, so nothing goes on drawing unseen.
        self.panel = nil
        host = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = SettingsMotion.reduced ? 0 : 0.12
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
                panel.contentView = nil
            }
        }
    }

    private func makePanel(_ demo: FeatureDemo, above window: NSWindow) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.appearance = window.appearance
        let host = NSHostingView(rootView: FeatureDemoView(demo: demo, began: Date()))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        self.host = host
        self.panel = panel
        // Another window in front, or the rows moving away under the pointer.
        endings = [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification, NSWindow.willStartLiveResizeNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { FeatureDemoCard.shared.hide() }
            }
        }
        scrolling = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { FeatureDemoCard.shared.hide() }
            return event
        }
        return panel
    }
}

struct FeatureDemoView: View {
    let demo: FeatureDemo
    let began: Date

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(alignment: .leading, spacing: 9) {
            Group {
                if SettingsMotion.reduced {
                    FeatureDemoScene(demo: demo, time: DemoTime(seconds: demo.still))
                } else {
                    TimelineView(.animation) { context in
                        let seconds = max(context.date.timeIntervalSince(began), 0)
                        FeatureDemoScene(demo: demo, time: DemoTime(seconds: seconds.truncatingRemainder(dividingBy: demo.length)))
                    }
                }
            }
            .frame(width: FeatureDemoScene.size.width, height: FeatureDemoScene.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            Text(demo.caption)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(2, reservesSpace: true)
                .frame(width: FeatureDemoScene.size.width - 8, alignment: .leading)
                .padding(.horizontal, 4)
        }
        .padding(8)
        .padding(.bottom, 2)
        .background {
            ZStack {
                LightBlurBackground(radius: 24)
                Color.black.opacity(0.5)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
        .fixedSize()
        .accessibilityHidden(true) // the row says it in words
    }
}

/// Behind a row, for the pointer. Clicks go to the row.
struct FeatureDemoArea: NSViewRepresentable {
    let demo: FeatureDemo

    func makeNSView(context: Context) -> Area { Area(demo) }
    func updateNSView(_ view: Area, context: Context) {}
    static func dismantleNSView(_ view: Area, coordinator: ()) { FeatureDemoCard.shared.leave(view.demo) }

    final class Area: NSView {
        let demo: FeatureDemo

        init(_ demo: FeatureDemo) {
            self.demo = demo
            super.init(frame: .zero)
            clipsToBounds = true // or the visible part reaches over the whole window
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                           owner: self))
        }

        override func mouseEntered(with event: NSEvent) { FeatureDemoCard.shared.enter(demo, row: self) }
        override func mouseMoved(with event: NSEvent) { FeatureDemoCard.shared.enter(demo, row: self) }
        override func mouseExited(with event: NSEvent) { FeatureDemoCard.shared.leave(demo) }
    }
}
