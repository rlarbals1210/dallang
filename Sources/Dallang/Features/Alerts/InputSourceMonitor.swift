import AppKit
import Carbon

/// Flashes "한" / "A" in the notch whenever the keyboard input source changes.
@MainActor
final class InputSourceMonitor {
    static let shared = InputSourceMonitor()
    static let enabledKey = "alerts.inputSource"

    private var lastSourceID: String?
    private var started = false

    private init() {
        UserDefaults.standard.register(defaults: [Self.enabledKey: true])
    }

    func start() {
        guard !started else { return }
        started = true
        lastSourceID = Self.currentSource()?.id
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { InputSourceMonitor.shared.sourceChanged() }
        }
    }

    private func sourceChanged() {
        guard let source = Self.currentSource(), source.id != lastSourceID else { return }
        lastSourceID = source.id
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }

        let glyph: String
        switch source.language {
        case "ko": glyph = "한"
        case "ja": glyph = "あ"
        case let lang where lang.hasPrefix("zh"): glyph = "中"
        default: glyph = "A"
        }
        // The same letter for French or German: those also say their name.
        let needsName = glyph == "A" && source.language != "en"
        NotchAlertCoordinator.shared.show(
            NotchAlert(style: .glyph(glyph), title: source.name, value: needsName ? source.name : nil),
            duration: 0.9
        )
    }

    private static func currentSource() -> (id: String, name: String, language: String)? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        func string(_ key: CFString) -> String? {
            guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
            return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
        }
        var language = ""
        if let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) {
            let languages = Unmanaged<CFArray>.fromOpaque(raw).takeUnretainedValue() as? [String]
            language = languages?.first ?? ""
        }
        guard let id = string(kTISPropertyInputSourceID) else { return nil }
        return (id, string(kTISPropertyLocalizedName) ?? id, language)
    }
}
