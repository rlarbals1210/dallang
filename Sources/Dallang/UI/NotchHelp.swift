import AppKit
import SwiftUI

enum HintLayout {
    static func origin(anchor: CGRect, size: CGSize, area: CGRect) -> CGPoint {
        let below = anchor.maxY + 6
        let y = below + size.height <= area.maxY ? below : anchor.minY - size.height - 6
        return CGPoint(x: max(area.minX, min(anchor.midX - size.width / 2, area.maxX - size.width)),
                       y: max(area.minY, min(y, area.maxY - size.height)))
    }
}

// One pending hint per panel. The target lives in a scrolling form, but the
// bubble is drawn above the entire open notch, outside the form's clip.
@MainActor
final class NotchHints: ObservableObject {
    struct Item {
        let text: String
        let rect: CGRect
    }
    @Published private(set) var item: Item?
    private weak var target: HintTrackingView?
    private var pending: Task<Void, Never>?

    func enter(_ view: HintTrackingView) {
        guard !view.text.isEmpty, view.hoveredRect != nil else { return }
        dismiss()
        target = view
        pending = Task { [weak self, weak view] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, let view, target === view, view.hints === self,
                  !view.text.isEmpty, let rect = view.hoveredRect else { return }
            item = Item(text: view.text, rect: rect)
        }
    }

    func refreshText(_ view: HintTrackingView) {
        guard target === view, let current = item, current.text != view.text else { return }
        guard !view.text.isEmpty, let rect = view.hoveredRect else { dismiss(); return }
        item = Item(text: view.text, rect: rect)
    }

    func leave(_ view: NSView) {
        if target === view { dismiss() }
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        target = nil
        if item != nil { item = nil }
    }
}

private struct HintKey: EnvironmentKey {
    static let defaultValue: NotchHints? = nil
}

extension EnvironmentValues {
    var notchHints: NotchHints? {
        get { self[HintKey.self] }
        set { self[HintKey.self] = newValue }
    }
}

extension View {
    func notchHelp(_ text: String) -> some View {
        background(HintTarget(text: text)).accessibilityHint(Text(text))
    }
}

class HintTrackingView: NSView {
    weak var hints: NotchHints?
    var text = ""
    private var inside = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Views no longer clip by default (macOS 14), so `visibleRect` reached
        // over the whole window: every hint reacted anywhere on the notch and
        // showed up at its top.
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The part of this view that can be seen, never more than the view itself.
    var shownRect: CGRect { visibleRect.intersection(bounds) }

    var hoveredRect: CGRect? {
        let shown = shownRect
        guard let window, NSEvent.pressedMouseButtons == 0, !isHiddenOrHasHiddenAncestor,
              shown.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        else { return nil }
        return window.convertToScreen(convert(shown, to: nil))
    }

    override func mouseEntered(with event: NSEvent) { hoverChanged(true) }
    override func mouseExited(with event: NSEvent) { hoverChanged(false) }

    func hoverChanged(_ inside: Bool) {
        self.inside = inside
        if inside { hints?.enter(self) } else { hints?.leave(self) }
    }

    func configure(_ presenter: NotchHints?, text: String) {
        let resumed = inside && hints == nil && presenter != nil
        let changed = self.text != text
        hints = presenter
        self.text = text
        guard inside, let presenter, resumed || changed else { return }
        // Never publish during a SwiftUI update. A card may have closed while
        // the pointer was already on the next control, without another enter.
        DispatchQueue.main.async { [weak self, weak presenter] in
            guard let self, let presenter, self.hints === presenter, self.inside else { return }
            if resumed {
                presenter.enter(self)
            } else {
                presenter.refreshText(self)
            }
        }
    }
}

private struct HintTarget: NSViewRepresentable {
    let text: String
    @Environment(\.notchHints) private var hints

    func makeNSView(context: Context) -> HintTrackingView {
        let view = HintTrackingView()
        // Track inactive windows without activating this panel or intercepting clicks.
        view.addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: view, userInfo: nil))
        return view
    }

    func updateNSView(_ view: HintTrackingView, context: Context) {
        view.configure(hints, text: text)
    }

    static func dismantleNSView(_ view: HintTrackingView, coordinator: ()) {
        view.hints?.leave(view)
        view.hints = nil
    }
}

struct NotchHintOverlay: View {
    @ObservedObject var hints: NotchHints
    let screenRect: CGRect
    let top: CGFloat

    var body: some View {
        GeometryReader { geo in
            if let item = hints.item {
                let area = CGRect(x: 18, y: top + 4, width: max(0, geo.size.width - 36),
                                  height: max(0, geo.size.height - top - 22))
                let anchor = CGRect(x: item.rect.midX - screenRect.minX, y: screenRect.maxY - item.rect.maxY,
                                    width: 0, height: item.rect.height)
                let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
                let width = min(230, max(1, area.width - 20))
                let bounds = (item.text as NSString).boundingRect(with: CGSize(width: width, height: 1000),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
                let size = CGSize(width: min(width, ceil(bounds.width) + 4) + 20,
                                  height: min(48, ceil(bounds.height) + 3) + 12)
                let point = HintLayout.origin(anchor: anchor, size: size, area: area)
                Text(item.text)
                    .font(Font(font))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .padding(.horizontal, 10)
                    .frame(width: size.width, height: size.height)
                    .background(RoundedRectangle(cornerRadius: DS.rowRadius).fill(Color(white: 0.14).opacity(0.98)))
                    .overlay(RoundedRectangle(cornerRadius: DS.rowRadius).strokeBorder(.white.opacity(0.15)))
                    .shadow(color: .black.opacity(0.32), radius: 6, y: 2)
                    .offset(x: point.x, y: point.y)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(SettingsMotion.reduced || hints.item == nil ? nil : .easeOut(duration: 0.1),
                   value: hints.item != nil)
    }
}
