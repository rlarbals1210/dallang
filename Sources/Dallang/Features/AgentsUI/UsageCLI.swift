import Foundation

/// What an installed agent CLI said about its plan limits. The CLIs use and
/// renew their own login; Dallang never opens the credentials.
struct UsageReading: Equatable {
    let windows: [AgentUsageWindow]
    /// Codex credits balance, when reported.
    var credits: Double?
    let plan: String?
}

enum UsageOutcome: Equatable {
    case loaded(UsageReading)
    case notInstalled
    case needsLogin
    /// This CLI is too old to know the question.
    case outdated
    case limited
    case failed
}

/// A helper program that speaks one JSON object per line over stdin and
/// stdout. Everything here blocks — use it off the main actor.
final class JSONLineProcess {
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private let done = DispatchSemaphore(value: 0)
    private let deadline: Date
    private var buffer = Data()

    static func installed(_ candidates: [String]) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    init?(path: String, arguments: [String], timeout: TimeInterval) {
        deadline = Date().addingTimeInterval(timeout)
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        // Not a project folder: session lookups match processes by directory.
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        var env = ProcessInfo.processInfo.environment
        // An npm install is a script that needs node.
        env["PATH"] = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        // Dallang's own hook ignores runs with this mark.
        env["DALLANG_INTERNAL"] = "1"
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [done] _ in done.signal() }
        // The program may exit early; writing must then fail instead of killing Dallang.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { return nil }
    }

    func send(_ message: [String: Any]) -> Bool {
        guard var line = try? JSONSerialization.data(withJSONObject: message) else { return false }
        line.append(0x0A)
        return (try? input.fileHandleForWriting.write(contentsOf: line)) != nil
    }

    /// The next object that matches; others are skipped. Nil at the deadline.
    func next(where matches: ([String: Any]) -> Bool) -> [String: Any]? {
        let fd = output.fileHandleForReading.fileDescriptor
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            while let end = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[buffer.index(after: end)...])
                if let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                   matches(object) { return object }
            }
            let left = deadline.timeIntervalSinceNow
            guard left > 0, buffer.count < 1 << 20 else { return nil }
            var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let state = poll(&ready, 1, Int32(left * 1000) + 1)
            if state < 0 && errno == EINTR { continue }
            guard state > 0 else { return nil }
            let count = read(fd, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            buffer.append(contentsOf: chunk.prefix(count))
        }
    }

    /// Closing its input is how these programs are told to quit.
    func close() {
        try? input.fileHandleForWriting.close()
        if done.wait(timeout: .now() + 1) == .timedOut { stopGroup() }
        try? output.fileHandleForReading.close()
    }

    /// Ends a child that did not quit in time, helpers included.
    private func stopGroup() {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        // Only target a group led by the exact child we launched. Helpers
        // can outlive the leader if they ignore the initial termination.
        if pid > 1, pid != getpgrp(), getpgid(pid) == pid {
            kill(-pid, SIGTERM)
            let grace = DispatchTime.now() + .milliseconds(500)
            while DispatchTime.now() < grace && kill(-pid, 0) == 0 { usleep(10_000) }
            // A group can survive with no leader. Never signal a new leader.
            if process.isRunning || (getpgid(pid) == -1 && errno == ESRCH) {
                kill(-pid, SIGKILL)
            }
        } else if pid > 1, process.isRunning {
            kill(pid, SIGTERM)
            if done.wait(timeout: .now() + .milliseconds(500)) == .timedOut, process.isRunning {
                kill(pid, SIGKILL)
            }
        }
    }
}

/// Lenient readers for values in usage answers.
enum UsageValue {
    static func number(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }

    // Formatting through ISO8601DateFormatter is thread-safe after configuration.
    nonisolated(unsafe) private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    nonisolated(unsafe) private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Accepts ISO8601 strings and epoch seconds/milliseconds.
    static func date(_ value: Any?) -> Date? {
        if let s = value as? String {
            return isoFractional.date(from: s) ?? iso.date(from: s)
        }
        if let d = number(value) {
            let seconds = d > 1e12 ? d / 1000 : d
            return Date(timeIntervalSince1970: seconds)
        }
        return nil
    }
}
