import SwiftUI
import Combine

/// A short message shown in the closed notch wings (input-source switch,
/// usage-limit warning, …). Lower priority than the volume/brightness HUD.
struct NotchAlert: Equatable {
    enum Style: Equatable {
        /// A letter (e.g. "한" / "A").
        case glyph(String)
        /// An SF Symbol.
        case symbol(String)
    }

    var id = UUID()
    var style: Style
    /// Said by VoiceOver, with the detail.
    var title: String
    var detail: String?
    /// All that is shown beside the symbol: a number or a word.
    var value: String? = nil
    var tint: Color = .white
    var quota: AgentProvider? = nil
    var usageChange: AgentProvider? = nil

    /// Shown by its own icon instead of a symbol.
    var provider: AgentProvider? { quota ?? usageChange }

    /// A letter says enough by itself.
    var shownValue: String? {
        if case .glyph = style { return value }
        return value ?? title
    }
}

@MainActor
final class NotchAlertCoordinator: ObservableObject {
    static let shared = NotchAlertCoordinator()

    @Published private(set) var current: NotchAlert?
    private var hideTask: Task<Void, Never>?

    private struct Entry {
        let alert: NotchAlert
        let duration: TimeInterval
        let created = Date()
        var priority: Int {
            if alert.quota != nil { return 3 }
            if case .glyph = alert.style { return 0 }
            return isWarning(alert.tint) ? 2 : 1
        }
    }
    private var observers = Set<AnyCancellable>()
    private var closed = Set<ObjectIdentifier>()
    private var suppressed = Set<ObjectIdentifier>()
    private var opened = Set<ObjectIdentifier>()
    func setOpen(_ id: ObjectIdentifier, _ value: Bool) {
        if value { opened.insert(id) } else { opened.remove(id) }
        update()
    }

    private var hud = false

    func setSuppressed(_ id: ObjectIdentifier, _ hidden: Bool) {
        if hidden { suppressed.insert(id) } else { suppressed.remove(id) }
        update()
    }

    private var queue: [Entry] = []
    private var active: Entry?
    private init() {}

    func start() {
        guard observers.isEmpty else { return }
        BatteryMonitor.shared.events.sink { [weak self] event in
            self?.show(ClosedNotchView.batteryAlert(event, battery: .shared), duration: 3)
        }.store(in: &observers)
        BluetoothMonitor.shared.events.sink { [weak self] event in
            // Connecting is announced by BluetoothBatteryService, with the battery.
            if event.connected { return }
            self?.show(NotchAlert(style: .symbol(event.deviceKind.symbolName), title: event.deviceName,
                                  detail: "연결 해제됨", value: "연결 해제"), duration: 3)
        }.store(in: &observers)
        SneakPeekCoordinator.shared.$visible.sink { [weak self] visible in
            self?.hud = visible
            self?.update()
        }.store(in: &observers)
    }

    func setClosed(_ id: ObjectIdentifier, _ value: Bool) {
        if value { closed.insert(id) } else { closed.remove(id) }
        update()
    }

    func dismissUsage(_ provider: AgentProvider) {
        func matches(_ entry: Entry) -> Bool {
            entry.alert.quota == provider || entry.alert.usageChange == provider
        }
        queue.removeAll(where: matches)
        if let active, matches(active) {
            hideTask?.cancel()
            self.active = nil
            current = nil
            update()
        }
    }

    func show(_ alert: NotchAlert, duration: TimeInterval) {
        let entry = Entry(alert: alert, duration: duration)
        func same(_ other: Entry) -> Bool {
            if let provider = alert.quota { return other.alert.quota == provider }
            if entry.priority == 0 && other.priority == 0 { return true }
            return other.alert.style == alert.style && other.alert.title == alert.title
        }
        queue.removeAll(where: same)
        if let active, same(active) { self.active = nil; hideTask?.cancel(); current = nil }
        queue.append(entry)
        update()
    }

    private func update() {
        let hidden = hud || !opened.isSubset(of: suppressed) || closed.isSubset(of: suppressed)
        if let active, hidden || queue.contains(where: { $0.priority > active.priority }) {
            hideTask?.cancel()
            if active.priority > 0 { queue.insert(active, at: 0) }
            self.active = nil
            current = nil
        }
        queue.removeAll { $0.priority < 2 && -$0.created.timeIntervalSinceNow > ($0.priority == 0 ? 1 : 60) }
        queue.sort { $0.priority > $1.priority }
        queue = Array(queue.prefix(max(5, queue.prefix { $0.priority >= 2 }.count)))
        guard !hidden, active == nil, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        active = next
        withAnimation(.spring(response: 0.42, dampingFraction: 0.74)) { current = next.alert }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.duration))
            guard let self, !Task.isCancelled else { return }
            active = nil
            withAnimation(.easeOut(duration: 0.25)) { self.current = nil }
            update()
        }
    }
}

// MARK: - Wing views

/// The system colours, so they match the open notch.
private func systemTint(_ tint: Color) -> Color {
    switch tint {
    case .orange: return Color(nsColor: .systemOrange)
    case .red: return Color(nsColor: .systemRed)
    case .green: return Color(nsColor: .systemGreen)
    case .yellow: return Color(nsColor: .systemYellow)
    default: return tint
    }
}

/// Warnings go before good news (green) and info.
private func isWarning(_ tint: Color) -> Bool {
    tint == .orange || tint == .red
}

/// Width of one character in "Latin-width" units (Hangul/CJK ≈ 1.7).
private func wingUnit(_ ch: Character) -> Double {
    ch.unicodeScalars.contains { $0.value >= 0x1100 && !(0x2000...0x206F).contains($0.value) } ? 1.7 : 1
}

func wingUnits(_ text: String) -> Double {
    text.reduce(0) { $0 + wingUnit($1) }
}

/// Shortens to about `limit` units, ending in "…". The closed notch lays
/// wings out at their ideal width, so text has to be shortened itself.
func clippedForWing(_ text: String, limit: Double) -> String {
    guard wingUnits(text) > limit else { return text }
    var units = 0.0
    var out = ""
    for ch in text {
        units += wingUnit(ch)
        if units > limit - 1 { break } // leave room for "…"
        out.append(ch)
    }
    return out.trimmingCharacters(in: .whitespaces) + "…"
}

/// Left wing: only the symbol. It carries the colour and says what it is about.
struct NotchAlertLeftWing: View {
    let alert: NotchAlert

    var body: some View {
        Group {
            if let provider = alert.provider {
                ProviderBadge(provider: provider).scaleEffect(0.82)
            } else {
                switch alert.style {
                case .glyph(let text): Text(text).font(.system(size: 13, weight: .semibold, design: .rounded))
                case .symbol(let name): Image(systemName: name).font(.system(size: 13, weight: .medium))
                }
            }
        }
        .foregroundStyle(systemTint(alert.tint))
        .frame(width: 20)
        .padding(.leading, 11)
        .padding(.trailing, 6)
        .transition(.scale(scale: 0.6).combined(with: .opacity))
        .id(alert.id)
        // What the wings leave out, in words.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([alert.title, alert.detail].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Right wing: one value in white. Beside a provider's own icon, which can't be
/// tinted, it takes the colour of a warning.
struct NotchAlertRightWing: View {
    let alert: NotchAlert

    var body: some View {
        if let value = alert.shownValue {
            // The closed notch lays wings out at their ideal width, where text
            // is never cut off by itself.
            Text(clippedForWing(value, limit: 16))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(alert.provider == nil ? Color.white : systemTint(alert.tint))
                .lineLimit(1)
                .fixedSize()
                .padding(.leading, 6)
                .padding(.trailing, 13)
                .transition(.opacity.combined(with: .offset(x: -8)))
                .id(alert.id)
                .accessibilityHidden(true)
        }
    }
}
