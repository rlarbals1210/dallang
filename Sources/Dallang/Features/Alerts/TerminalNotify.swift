import AppKit
import SwiftUI

/// "오래 걸린 터미널 명령 완료" alerts. A small zsh hook (installed into
/// ~/.zshrc between markers) times each command and, when one ran longer
/// than the threshold, sends completion metadata to Dallang's private socket.
@MainActor
enum TerminalNotify {
    static let installKey = "terminalNotify.installationID"
    private static var lastNotice: TimeInterval?
    static let minSecondsKey = "terminalNotify.minSeconds"
    private static let startMarker = "# >>> Dallang terminal notify >>>"
    private static let endMarker = "# <<< Dallang terminal notify <<<"

    static var zshrcURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".zshrc")
    }

    static var isInstalled: Bool {
        ((try? String(contentsOf: zshrcURL, encoding: .utf8)) ?? "").contains(startMarker)
    }

    static var needsUpdate: Bool {
        isInstalled && (UserDefaults.standard.string(forKey: installKey) == nil ||
            (try? String(contentsOf: zshrcURL, encoding: .utf8).contains(block)) != true)
    }

    private static var block: String {
        let bundleID = Bundle.main.bundleIdentifier ?? "io.github.rlarbals1210.dallang"
        return """
        \(startMarker)
        # Dallang(노치 앱)이 오래 걸린 명령이 끝나면 알려줘요. 지우려면 Dallang 설정에서 제거하세요.
        zmodload zsh/datetime 2>/dev/null
        autoload -Uz add-zsh-hook
        __dallang_preexec() { __dallang_start=$EPOCHSECONDS; __dallang_cmd=${${(z)1}[(w)1]} }
        __dallang_precmd() {
          local exit_code=$?
          [[ -n ${__dallang_start:-} ]] || return 0
          local elapsed=$(( EPOCHSECONDS - __dallang_start ))
          unset __dallang_start
          (( elapsed >= 10 )) || return 0
          case ${__dallang_cmd:-} in
            claude|codex|vim|nvim|vi|nano|less|more|man|top|htop|btop|ssh|python|python3|ipython|node|irb|psql|mysql|sqlite3|tmux|screen|watch|tail) return 0 ;;
          esac
          local sock="$HOME/.dallang/events.sock"
          [[ -S $sock ]] || return 0
          # Dallang checks the user's minimum duration. Never hold up the prompt.
          (
            local install_id=$(/usr/bin/defaults read \(bundleID) \(installKey))
            [[ -n $install_id ]] || exit 0
            builtin print -r -- "terminal $install_id $exit_code $elapsed" | /usr/bin/nc -w 1 -U "$sock"
          ) </dev/null >/dev/null 2>&1 &!
          return 0
        }
        add-zsh-hook preexec __dallang_preexec
        add-zsh-hook precmd __dallang_precmd
        \(endMarker)
        """
    }

    @discardableResult
    static func install() -> Bool {
        guard edit(installing: true) else { return false }
        UserDefaults.standard.set(UUID().uuidString, forKey: installKey)
        return true
    }

    @discardableResult
    static func uninstall() -> Bool {
        guard edit(installing: false) else { return false }
        UserDefaults.standard.removeObject(forKey: installKey)
        return true
    }

    private static func edit(installing: Bool) -> Bool {
        let url = zshrcURL.resolvingSymlinksInPath()
        let fm = FileManager.default
        do {
            var text = ""
            let original: String?
            do { original = try String(contentsOf: url, encoding: .utf8) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                guard installing, (try? fm.destinationOfSymbolicLink(atPath: zshrcURL.path)) == nil else { return false }
                original = nil
            }
            text = original ?? ""
            if text.contains(startMarker) || text.contains(endMarker) {
                guard let start = text.range(of: startMarker),
                      let end = text.range(of: endMarker), start.upperBound <= end.lowerBound,
                      text.components(separatedBy: startMarker).count == 2,
                      text.components(separatedBy: endMarker).count == 2 else { return false }
                text.removeSubrange(start.lowerBound..<end.upperBound)
            } else if !installing { return true }
            if installing { text += "\n" + block + "\n" }
            if let original {
                try AgentHookInstaller.archive(Data(contentsOf: url), name: "zshrc")
                guard try String(contentsOf: url, encoding: .utf8) == original else { return false }
            }
            try text.write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch { return false }
    }

    static func shouldNotify(id: String, seconds: Int, now: TimeInterval) -> Bool {
        let defaults = UserDefaults.standard
        let minimum = defaults.object(forKey: minSecondsKey) as? Int ?? 30
        guard id == defaults.string(forKey: installKey),
              seconds >= max(10, minimum),
              lastNotice.map({ now - $0 >= 2 }) ?? true else { return false }
        lastNotice = now
        return true
    }

    static func handle(id: String, status: Int, seconds: Int) {
        guard shouldNotify(id: id, seconds: seconds, now: ProcessInfo.processInfo.systemUptime) else { return }
        let ok = status == 0

        let minutes = seconds / 60
        let duration = minutes > 0 ? "\(minutes)분 \(seconds % 60)초" : "\(seconds)초"
        NotchAlertCoordinator.shared.show(
            NotchAlert(style: .symbol(ok ? "checkmark.circle.fill" : "xmark.circle.fill"),
                       title: "터미널 작업",
                       detail: ok ? "완료 · \(duration)" : "실패(코드 \(status)) · \(duration)",
                       tint: ok ? .green : .red),
            duration: 6)
        NSSound(named: ok ? "Glass" : "Basso")?.play()
    }
}

/// Settings block (Live Activities → 알림).
struct TerminalNotifySettingsRow: View {
    @State private var installed = TerminalNotify.isInstalled
    @State private var outdated = TerminalNotify.needsUpdate
    @AppStorage(TerminalNotify.minSecondsKey) private var minSeconds = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("터미널 작업 완료 알림")
                Spacer()
                Button(installed ? "제거" : "설치") {
                    if installed { TerminalNotify.uninstall() } else { TerminalNotify.install() }
                    outdated = TerminalNotify.needsUpdate
                    installed = TerminalNotify.isInstalled
                }
            }
            if installed {
                Picker("이보다 오래 걸린 명령만", selection: $minSeconds) {
                    Text("10초").tag(10)
                    Text("30초").tag(30)
                    Text("1분").tag(60)
                    Text("5분").tag(300)
                }
            }
            Text(outdated ? "알림을 업데이트하려면 제거 후 다시 설치하고 새 터미널 창을 열어 주세요." : installed
                 ? "새 터미널 창부터 Dallang 실행 중에 알려줘요. claude·vim·ssh 같은 대화형 명령은 제외해요."
                 : "~/.zshrc에 짧은 설정을 추가해요. 기존 파일은 먼저 백업하고, 언제든 여기서 제거할 수 있어요.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}
