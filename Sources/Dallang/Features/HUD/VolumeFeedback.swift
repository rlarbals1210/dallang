import AppKit

/// The system volume "pop", played like macOS does — only when
/// "Play feedback when volume is changed" is on in Sound settings.
@MainActor
enum VolumeFeedback {
    private static var sound: NSSound? = {
        let paths = [
            "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff",
            "/System/Library/Sounds/Pop.aiff",
        ]
        for path in paths where FileManager.default.fileExists(atPath: path) {
            if let sound = NSSound(contentsOfFile: path, byReference: true) { return sound }
        }
        return nil
    }()

    static func play() {
        guard enabled, let sound else { return }
        sound.stop()
        sound.play()
    }

    private static var enabled: Bool {
        let value = CFPreferencesCopyValue(
            "com.apple.sound.beep.feedback" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost)
        return (value as? NSNumber)?.intValue == 1
    }
}
