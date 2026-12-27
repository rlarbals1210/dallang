import Foundation
import Darwin

/// User-private, one-way lifecycle events.
final class AgentSocketServer {

    static let socketPath = NSHomeDirectory() + "/.dallang/events.sock"
    var onTerminalCompletion: ((String, Int, Int) -> Void)?
    var onEnvelope: ((AgentHookEnvelope) -> Void)?

    private let queue = DispatchQueue(label: "dallang.agents.socket", qos: .utility)
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?

    private final class Connection {
        let fd: Int32
        var source: DispatchSourceRead?
        var buffer = Data()
        var handledEnvelope = false
        init(fd: Int32) { self.fd = fd }
    }

    private var connections: [Int32: Connection] = [:]
    static let connectionLimit = 32
    private let maxLineBytes = 1 << 20 // 1 MB safety cap per envelope

    deinit { stop() }

    // MARK: - Lifecycle

    /// Bind and start accepting. Returns false if another live server owns the socket
    /// (e.g. a second Dallang instance) or the socket could not be created.
    @discardableResult
    func start() -> Bool {
        var ok = false
        queue.sync { ok = self.startLocked() }
        return ok
    }

    func stop() {
        queue.sync {
            acceptSource?.cancel()
            acceptSource = nil
            if listenFD >= 0 {
                listenFD = -1
                unlink(AgentSocketServer.socketPath)
            }
            for (_, conn) in connections {
                conn.source?.cancel()
            }
            connections.removeAll()
        }
    }

    private func startLocked() -> Bool {
        guard listenFD < 0 else { return true }

        let directory = NSHomeDirectory() + "/.dallang"
        if mkdir(directory, 0o700) != 0 && errno != EEXIST { return false }
        var info = stat()
        guard lstat(directory, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFDIR, chmod(directory, 0o700) == 0 else { return false }
        // Stale-socket probe: if a connect succeeds another server is live; if it
        // fails with ECONNREFUSED the file is a stale leftover and safe to unlink.
        if FileManager.default.fileExists(atPath: AgentSocketServer.socketPath) {
            let probe = socket(AF_UNIX, SOCK_STREAM, 0)
            if probe >= 0 {
                let result = AgentSocketServer.withSockaddrUn(AgentSocketServer.socketPath) { sa, len in
                    connect(probe, sa, len)
                }
                let err = errno
                close(probe)
                if result == 0 {
                    NSLog("Dallang: another process is already serving \(AgentSocketServer.socketPath); socket server not started")
                    return false
                }
                if err != ECONNREFUSED && err != ENOENT {
                    return false
                }
            }
            unlink(AgentSocketServer.socketPath)
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            NSLog("Dallang: socket() failed: \(String(cString: strerror(errno)))")
            return false
        }

        let bindResult = AgentSocketServer.withSockaddrUn(AgentSocketServer.socketPath) { sa, len in
            bind(fd, sa, len)
        }
        guard bindResult == 0 else {
            NSLog("Dallang: bind(\(AgentSocketServer.socketPath)) failed: \(String(cString: strerror(errno)))")
            close(fd)
            return false
        }
        guard chmod(AgentSocketServer.socketPath, 0o600) == 0, listen(fd, 16) == 0 else {
            NSLog("Dallang: listen failed: \(String(cString: strerror(errno)))")
            close(fd)
            unlink(AgentSocketServer.socketPath)
            return false
        }

        AgentSocketServer.setNonBlocking(fd)
        listenFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in self?.acceptPending() }
        source.resume()
        acceptSource = source
        NSLog("Dallang: agent socket listening at \(AgentSocketServer.socketPath)")
        return true
    }

    // MARK: - Accept / read

    private func acceptPending() {
        // Yield to read/cancel handlers even under continuous connection churn.
        for _ in 0..<Self.connectionLimit {
            let clientFD = accept(listenFD, nil, nil)
            if clientFD < 0 {
                // EAGAIN/EWOULDBLOCK = drained; anything else is transient.
                return
            }
            var uid = uid_t(), gid = gid_t()
            guard connections.count < Self.connectionLimit,
                  getpeereid(clientFD, &uid, &gid) == 0, uid == getuid() else {
                close(clientFD)
                continue
            }
            AgentSocketServer.setNonBlocking(clientFD)
            var noSigpipe: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigpipe, socklen_t(MemoryLayout<Int32>.size))
            let conn = Connection(fd: clientFD)
            let source = DispatchSource.makeReadSource(fileDescriptor: clientFD, queue: queue)
            source.setEventHandler { [weak self, weak conn] in
                guard let self, let conn else { return }
                self.readAvailable(conn)
            }
            source.setCancelHandler { [weak self] in
                close(clientFD)
                self?.connections.removeValue(forKey: clientFD)
            }
            queue.asyncAfter(deadline: .now() + 5) { [weak conn] in conn?.source?.cancel() }
            connections[clientFD] = conn
            conn.source = source
            source.resume()
        }
    }

    private func readAvailable(_ conn: Connection) {
        var sawEOF = false
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(conn.fd, &chunk, chunk.count)
            if n > 0 {
                conn.buffer.append(contentsOf: chunk[0..<n])
                if conn.buffer.count > maxLineBytes {
                    conn.source?.cancel()
                    return
                }
            } else if n == 0 {
                sawEOF = true
                break
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK { break }
                if errno == EINTR { continue }
                sawEOF = true
                break
            }
        }

        // Envelopes are newline-terminated; the client may also shutdown(WR) right
        // after sending, so EOF with a non-empty buffer is a complete envelope too.
        while let newline = conn.buffer.firstIndex(of: 0x0A) {
            let lineData = conn.buffer.prefix(upTo: newline)
            conn.buffer.removeSubrange(...newline)
            handleLine(Data(lineData), conn: conn)
            if conn.handledEnvelope { break }
        }
        if sawEOF {
            if !conn.handledEnvelope, !conn.buffer.isEmpty {
                handleLine(conn.buffer, conn: conn)
                conn.buffer.removeAll()
            }
            conn.source?.cancel()
        }
    }

    private func handleLine(_ data: Data, conn: Connection) {
        guard !conn.handledEnvelope else { return }
        guard !data.isEmpty else { return }
        conn.handledEnvelope = true
        conn.source?.cancel()
        // The shell hook sends only a per-install identifier and two decimal numbers.
        if data.starts(with: Data("terminal ".utf8)) {
            guard data.count <= 80, let text = String(data: data, encoding: .ascii) else { return }
            let parts = text.split(separator: " ", omittingEmptySubsequences: false)
            guard parts.count == 4, UUID(uuidString: String(parts[1])) != nil,
                  let status = Int(parts[2]), (0...255).contains(status),
                  let seconds = Int(parts[3]), (10...31_536_000).contains(seconds) else { return }
            let id = String(parts[1])
            DispatchQueue.main.async { [weak self] in self?.onTerminalCompletion?(id, status, seconds) }
        } else if let envelope = AgentHookEnvelope(jsonLine: data) {
            DispatchQueue.main.async { [weak self] in self?.onEnvelope?(envelope) }
        }
    }

    // MARK: - Helpers

    private static func setNonBlocking(_ fd: Int32) {
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    }

    private static func withSockaddrUn(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        let pathBytes = Array(path.utf8)
        guard pathBytes.count <= maxLen else { return -1 }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in pathBytes.enumerated() {
                raw[i] = b
            }
            raw[pathBytes.count] = 0
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                body(sa, len)
            }
        }
    }
}
