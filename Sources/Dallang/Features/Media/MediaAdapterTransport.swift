import AppKit

/// Runs `Sources/MediaRemoteAdapter` inside `/usr/bin/perl` and turns its
/// output into playback states. Only Apple's own programs may read "now
/// playing" since macOS 15.4, and perl is one that can load a library.
final class MediaAdapterTransport {

    /// Called on the main queue with each update; nil = nothing is playing.
    var onUpdate: ((MediaPlaybackState?) -> Void)?
    /// Called on the main queue when the stream exits (crash or system kill).
    var onTerminated: (() -> Void)?

    private var process: Process?
    private var feed = MediaFeed()
    private var artwork: NSImage?
    private var pendingEmpty: DispatchWorkItem?
    private var intentionalStop = false
    private let commandQueue = DispatchQueue(label: "dallang.media.adapter.commands")

    // MARK: - Files

    /// Both are put into the app by scripts/build-app.sh.
    private static let libraryPath = existing(Bundle.main.privateFrameworksURL, "libMediaRemoteAdapter.dylib")
    private static let scriptPath = existing(Bundle.main.resourceURL, "mediaremote-adapter.pl")

    private static func existing(_ folder: URL?, _ name: String) -> String? {
        guard let path = folder?.appendingPathComponent(name).path,
              FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }

    static var isAvailable: Bool { libraryPath != nil && scriptPath != nil }

    private static func perl(_ arguments: [String]) -> Process? {
        guard let scriptPath, let libraryPath else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [scriptPath, libraryPath] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }

    // MARK: - Streaming

    func start() {
        guard process == nil else { return }
        // The delay gathers the bursts players send when the track changes.
        guard let proc = Self.perl(["stream", "--micros", "--debounce=100"]) else {
            NSLog("Dallang/Media: now-playing files are missing from the app")
            return
        }
        intentionalStop = false
        feed = MediaFeed()
        artwork = nil
        var environment = ProcessInfo.processInfo.environment
        // The helper quits by itself if Dallang is killed (ParentWatch.c).
        environment["DALLANG_WATCH_PARENT"] = "1"
        proc.environment = environment

        let output = Pipe()
        proc.standardOutput = output
        // The buffer is closure-local: handler invocations are serialized on the
        // FileHandle's internal queue and each launch gets a fresh buffer, so
        // start()/stop() on the main thread never race it.
        var lineBuffer = Data()
        output.fileHandleForReading.readabilityHandler = { [weak self, weak proc] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            lineBuffer.append(data)
            let newline = UInt8(ascii: "\n")
            while let idx = lineBuffer.firstIndex(of: newline) {
                let lineData = lineBuffer.subdata(in: lineBuffer.startIndex..<idx)
                lineBuffer.removeSubrange(lineBuffer.startIndex...idx)
                DispatchQueue.main.async { [weak self, weak proc] in
                    guard let self, let proc, self.process === proc else { return }
                    self.handleLine(lineData)
                }
            }
        }

        proc.terminationHandler = { [weak self] finished in
            DispatchQueue.main.async {
                guard let self, self.process === finished else { return }
                self.process = nil
                if !self.intentionalStop { self.onTerminated?() }
            }
        }

        do {
            try proc.run()
            process = proc
        } catch {
            NSLog("Dallang/Media: failed to launch the now-playing helper: \(error)")
        }
    }

    func stop() {
        intentionalStop = true
        pendingEmpty?.cancel()
        (process?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        process?.terminate()
        process = nil
    }

    /// Always called on the main queue, only for the current process' output.
    private func handleLine(_ line: Data) {
        guard feed.apply(line) else { return }
        pendingEmpty?.cancel()
        if feed.artworkChanged { artwork = feed.artwork.flatMap { NSImage(data: $0) } }
        guard feed.isEmpty else {
            onUpdate?(MediaPlaybackState(feed: feed, artwork: artwork))
            return
        }
        // Players go blank for a moment between two tracks; don't flash
        // "nothing playing" for that.
        let work = DispatchWorkItem { [weak self] in self?.onUpdate?(nil) }
        pendingEmpty = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    // MARK: - Commands

    /// One short perl run per command, in order.
    func send(_ command: MediaCommand) {
        commandQueue.async {
            guard let proc = Self.perl(command.arguments) else { return }
            proc.standardOutput = FileHandle.nullDevice
            do {
                try proc.run()
                proc.waitUntilExit()
            } catch {
                NSLog("Dallang/Media: player command failed: \(error)")
            }
        }
    }
}

extension MediaPlaybackState {
    init(feed: MediaFeed, artwork: NSImage?) {
        let playing = feed.number("playing") == 1
        let bundle = feed.bundleIdentifier
        // MediaRemote's own numbers, see MediaCommand.
        let shuffles: [Int: ShuffleMode] = [2: .albums, 3: .songs]
        let repeats: [Int: RepeatMode] = [2: .one, 3: .all]
        self.init(
            title: feed.string("title") ?? "",
            artist: feed.string("artist") ?? "",
            album: feed.string("album") ?? "",
            artworkImage: artwork,
            bundleIdentifier: bundle,
            appName: bundle.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.localizedName },
            isPlaying: playing,
            duration: feed.seconds("durationMicros") ?? 0,
            elapsed: feed.seconds("elapsedTimeMicros") ?? 0,
            timestamp: feed.seconds("timestampEpochMicros").map { Date(timeIntervalSince1970: $0) } ?? Date(),
            playbackRate: feed.number("playbackRate") ?? (playing ? 1 : 0),
            shuffleMode: shuffles[feed.mode("shuffleMode")] ?? .off,
            repeatMode: repeats[feed.mode("repeatMode")] ?? .off
        )
        if let picture = artwork?.representations.first,
           Self.isBrowserLogo(CGSize(width: picture.pixelsWide, height: picture.pixelsHigh),
                              artist: artist, album: album, bundle: bundle) {
            artworkImage = nil
            isPlainVideo = true
        }
    }
}
