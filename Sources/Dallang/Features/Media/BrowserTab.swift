import AppKit

/// Finds the browser tab that is playing. Runs only when the user clicks the
/// player; nothing is looked up in the background.
@MainActor
enum BrowserTab {
    private static let chromeFamily: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.microsoft.edgemac",
        "com.brave.Browser", "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
    ]

    /// Brings the browser forward on the exact tab that's playing, matched by
    /// title. Returns false when it can't tell.
    static func focus(bundle: String, title: String) -> Bool {
        let isChrome = chromeFamily.contains(bundle)
        guard isChrome || bundle == "com.apple.Safari" else { return false }
        let titleProperty = isChrome ? "title" : "name"
        guard let titles = runScript("tell application id \"\(bundle)\" to get \(titleProperty) of every tab of every window"),
              titles.numberOfItems > 0 else { return false }
        let needle = normalize(title)
        guard !needle.isEmpty else { return false }
        for w in 1...titles.numberOfItems {
            guard let windowTitles = titles.atIndex(w), windowTitles.numberOfItems > 0 else { continue }
            for t in 1...windowTitles.numberOfItems {
                let tabTitle = normalize(windowTitles.atIndex(t)?.stringValue ?? "")
                guard tabTitle.contains(String(needle.prefix(24))) else { continue }
                let select = isChrome
                    ? "set active tab index of window \(w) to \(t)"
                    : "set current tab of window \(w) to tab \(t) of window \(w)"
                let script = """
                tell application id "\(bundle)"
                    \(select)
                    set index of window \(w) to 1
                    activate
                end tell
                """
                return runScript(script) != nil
            }
        }
        return false
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
    }

    private static func runScript(_ source: String) -> NSAppleEventDescriptor? {
        guard let script = NSAppleScript(source: "with timeout of 2 seconds\n\(source)\nend timeout") else { return nil }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        return error == nil ? result : nil
    }
}
