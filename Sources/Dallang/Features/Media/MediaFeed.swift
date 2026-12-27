import Foundation

/// Rebuilds the full "now playing" state from the adapter's lines: the first
/// line of a track is complete, later ones carry only what changed (so the
/// cover is not sent again and again).
struct MediaFeed {
    private(set) var fields: [String: Any] = [:]
    /// The last line brought a new cover, or took it away.
    private(set) var artworkChanged = false

    /// False for lines that are not data.
    mutating func apply(_ line: Data) -> Bool {
        guard let root = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              root["type"] as? String == "data",
              let payload = root["payload"] as? [String: Any] else { return false }
        let known = payload.filter { !($0.value is NSNull) }
        if root["diff"] as? Bool == true {
            for key in payload.keys { fields[key] = known[key] }
            artworkChanged = payload["artworkData"] != nil
        } else {
            fields = known
            artworkChanged = true
        }
        return true
    }

    var isEmpty: Bool { (string("title") ?? "").isEmpty }

    /// Browsers play through a helper process; the app the user knows is its parent.
    var bundleIdentifier: String? { string("parentApplicationBundleIdentifier") ?? string("bundleIdentifier") }

    var artwork: Data? { string("artworkData").flatMap { Data(base64Encoded: $0) } }

    func string(_ key: String) -> String? { fields[key] as? String }

    func number(_ key: String) -> Double? {
        guard let value = (fields[key] as? NSNumber)?.doubleValue, value.isFinite else { return nil }
        return value
    }

    /// MediaRemote counts its modes from 1 = off.
    func mode(_ key: String) -> Int { number(key).flatMap { Int(exactly: $0) } ?? 1 }

    /// The adapter's times are microseconds.
    func seconds(_ key: String) -> Double? { number(key).map { $0 / 1_000_000 } }
}

/// What the adapter can be told to do, as its command-line arguments.
enum MediaCommand: Equatable {
    case togglePlayPause, nextTrack, previousTrack
    case seek(TimeInterval)
    /// MediaRemote's own numbers: 1 off, 2 albums, 3 songs.
    case shuffle(Int)
    /// 1 off, 2 one, 3 all.
    case repeatMode(Int)

    var arguments: [String] {
        switch self {
        // --force: skip a slow check whether the player supports it.
        case .togglePlayPause: return ["send", "2", "--force"]
        case .nextTrack: return ["send", "4", "--force"]
        case .previousTrack: return ["send", "5", "--force"]
        case .seek(let seconds): return ["seek", String(Int((max(0, min(seconds, 1e9)) * 1_000_000).rounded()))]
        case .shuffle(let mode): return ["shuffle", String(mode)]
        case .repeatMode(let mode): return ["repeat", String(mode)]
        }
    }
}
