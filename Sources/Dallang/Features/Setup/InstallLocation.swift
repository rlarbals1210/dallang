import AppKit

/// Opened straight from the downloaded disk image, Dallang sits on a read-only
/// volume: it could never update itself and would be gone once the image is
/// ejected. So it asks to be moved first.
@MainActor
enum InstallLocation {
    static func isReadOnly(_ url: URL) -> Bool {
        // How the volume is mounted, straight from the system: the URL's own
        // read-only value failed the check on the system volume.
        var volume = statfs()
        guard statfs(url.path, &volume) == 0 else { return false }
        return volume.f_flags & UInt32(MNT_RDONLY) != 0
    }

    /// False: the user went to move it, so this copy should quit.
    static func shouldStart(_ app: URL = Bundle.main.bundleURL) -> Bool {
        guard isReadOnly(app) else { return true }
        // macOS runs a downloaded app from a hidden read-only copy until it is moved.
        let hiddenCopy = app.path.contains("/AppTranslocation/")
        let alert = NSAlert()
        alert.messageText = "Dallang을 응용 프로그램 폴더로 옮겨 주세요"
        alert.informativeText = (hiddenCopy
            ? "내려받은 Dallang을 응용 프로그램 폴더로 옮긴 뒤, 거기서 다시 열어 주세요."
            : "다음에 뜨는 창에서 Dallang을 옆의 Applications로 끌어다 놓고, 응용 프로그램 폴더에서 다시 열어 주세요.")
            + "\n\n여기서 바로 열면 새 버전으로 업데이트할 수 없어요."
        alert.addButton(withTitle: "옮기러 가기")
        alert.addButton(withTitle: "이번만 그냥 열기")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return true }
        NSWorkspace.shared.open(hiddenCopy ? URL(fileURLWithPath: "/Applications") : app.deletingLastPathComponent())
        return false
    }
}
