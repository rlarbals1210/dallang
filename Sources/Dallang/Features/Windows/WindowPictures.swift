import AppKit
import ScreenCaptureKit
import SwiftUI

/// What one window looked like last. Its views follow it, so a moving video
/// redraws one picture and not everything around it.
@MainActor
final class WindowPicture: ObservableObject {
    @Published private(set) var image: CGImage?
    fileprivate var shades: [UInt8] = []

    fileprivate func show(_ image: CGImage, shades: [UInt8]) {
        self.shades = shades
        if self.image == nil {
            withAnimation(.easeOut(duration: 0.15)) { self.image = image }
        } else {
            self.image = image
        }
    }
}

/// A window's picture, or something else until there is one.
struct WindowPictureView<Placeholder: View>: View {
    @ObservedObject var picture: WindowPicture
    let radius: CGFloat
    @ViewBuilder let placeholder: () -> Placeholder

    var body: some View {
        if let image = picture.image {
            Image(decorative: image, scale: 2)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .transition(.opacity)
        } else {
            placeholder()
        }
    }
}

/// The windows' pictures, for the Dock preview and ⌘Tab. In memory only, never
/// written to disk.
@MainActor
final class WindowPictures {
    static let shared = WindowPictures()

    private var all: [Int: WindowPicture] = [:]
    private var moves: NSObjectProtocol?
    /// The desktops on the screen now.
    private var desktops: Set<Int> = []

    private init() {}

    subscript(_ id: Int) -> WindowPicture {
        if let picture = all[id] { return picture }
        let picture = WindowPicture()
        all[id] = picture
        return picture
    }

    /// Windows closed since.
    func forget(allBut numbers: Set<Int>) {
        all = all.filter { numbers.contains($0.key) }
    }

    /// Follows the switches of the two features that show pictures.
    func sync() {
        let isWanted = [DockPreview.enabledKey, WindowSwitcher.enabledKey].contains { UserDefaults.standard.bool(forKey: $0) }
        guard isWanted != (moves != nil) else { return }
        let center = NSWorkspace.shared.notificationCenter
        if let moves {
            center.removeObserver(moves)
            self.moves = nil
            all = [:]
            return
        }
        moves = center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { WindowPictures.shared.moved() }
        }
        moved()
    }

    // MARK: Taking them

    private struct Shot: @unchecked Sendable { // pictures never change
        let image: CGImage
        let shades: [UInt8]
        /// Seen now or a moment ago, so whatever it shows is right.
        let isCurrent: Bool
    }

    /// One of each window, as they are ready: `height` points tall at most and
    /// twice as fine, for Retina displays.
    func take(_ windows: [(window: AppWindow, height: CGFloat)]) async {
        let wanted = windows.filter { $0.window.number != nil }
        guard !wanted.isEmpty, AppWindows.canCapture else { return }
        let onScreen = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true).windows
        await withTaskGroup(of: (Int, Shot?).self) { group in
            for (window, height) in wanted {
                guard let number = window.number else { continue }
                let target = onScreen?.first { $0.windowID == number }, id = window.id
                group.addTask {
                    if let target, let image = await Self.picture(of: target, height: height * 2) {
                        return (id, Shot(image: image, shades: Self.shades(of: image), isCurrent: true))
                    }
                    return (id, Self.shot(of: number, height: height * 2)) // minimized, or on another desktop
                }
            }
            for await (id, shot) in group where !Task.isCancelled { shot.map { keep($0, for: id) } }
        }
    }

    private func keep(_ shot: Shot, for id: Int) {
        let picture = self[id]
        guard shot.isCurrent || !Self.hasLostVideo(from: picture.shades, to: shot.shades) else { return }
        picture.show(shot.image, shades: shot.shades)
    }

    /// A browser stops drawing a video that can't be seen and leaves a black
    /// hole. So its last scene is kept right after leaving the desktop, while it
    /// is still there.
    private func moved() {
        let before = desktops, playing = VideoWindows.shared.playing
        Task {
            let (now, shots) = await Task.detached(priority: .userInitiated) { () -> (Set<Int>, [(Int, Shot)]) in
                let now = Desktops.current().visible
                let left = before.subtracting(now)
                guard !left.isEmpty, AppWindows.canCapture else { return (now, []) }
                return (now, WindowScene.now().windows(on: left, of: playing).prefix(4).compactMap { window in
                    Self.shot(of: window.number, height: 900, isCurrent: true).map { (Int(window.number), $0) }
                })
            }.value
            desktops = now
            for (id, shot) in shots { keep(shot, for: id) }
        }
    }

    /// The next moment of a moving window; nil when nothing changed.
    fileprivate func follow(_ number: CGWindowID, id: Int, height: CGFloat) async {
        let before = self[id].shades
        let shot = await Task.detached(priority: .userInitiated) { () -> Shot? in
            guard let whole = Desktops.picture(of: number, sharp: false), let image = Self.scaled(whole, height: height * 2) else { return nil }
            let shades = Self.shades(of: image)
            return shades == before ? nil : Shot(image: image, shades: shades, isCurrent: true)
        }.value
        if let shot, !Task.isCancelled { self[id].show(shot.image, shades: shot.shades) }
    }

    private nonisolated static func shot(of number: CGWindowID, height: CGFloat, isCurrent: Bool = false) -> Shot? {
        guard let whole = Desktops.picture(of: number, sharp: true), let image = scaled(whole, height: height), !isBlank(image) else { return nil }
        return Shot(image: image, shades: shades(of: image), isCurrent: isCurrent)
    }

    private nonisolated static func picture(of window: SCWindow, height: CGFloat) async -> CGImage? {
        let configuration = SCStreamConfiguration()
        let scale = min(height / max(window.frame.height, 1), 2)
        configuration.width = max(Int(window.frame.width * scale), 1)
        configuration.height = max(Int(window.frame.height * scale), 1)
        configuration.scalesToFit = true
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration)
    }

    // MARK: Looking at them

    private nonisolated static func scaled(_ image: CGImage, height: CGFloat) -> CGImage? {
        let scale = min(height / CGFloat(image.height), 1)
        let width = max(Int(CGFloat(image.width) * scale), 1), height = max(Int(CGFloat(image.height) * scale), 1)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Greys of a picture drawn this small.
    private nonisolated static func greys(of image: CGImage, width: Int, height: Int) -> [UInt8] {
        var greys = [UInt8](repeating: 0, count: width * height)
        greys.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.interpolationQuality = .medium
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return greys
    }

    private nonisolated static func shades(of image: CGImage) -> [UInt8] { greys(of: image, width: 24, height: 16) }

    private nonisolated static func isBlank(_ image: CGImage) -> Bool { isBlank(greys(of: image, width: 240, height: 150)) }

    /// Dark all over. Even a dark app has bright letters somewhere.
    nonisolated static func isBlank(_ greys: [UInt8]) -> Bool {
        let bright = greys.reduce(0) { $0 + ($1 > 60 ? 1 : 0) }
        return bright * 400 < greys.count // fewer than one in 400
    }

    /// A good part of it was light and is black now.
    nonisolated static func hasLostVideo(from old: [UInt8], to new: [UInt8]) -> Bool {
        guard !old.isEmpty, old.count == new.count else { return false }
        var lost = 0
        for (was, now) in zip(old, new) where was >= 36 && now <= 26 && was - now >= 16 { lost += 1 }
        return lost * 10 >= old.count
    }
}

/// Keeps the shown windows' pictures moving, about twelve times a second, while
/// a preview is open.
@MainActor
final class LiveWindows {
    static let shared = LiveWindows()
    private var work: Task<Void, Never>?

    private init() {}

    /// `windows` is asked again every time, for what should be moving then.
    func start(_ windows: @escaping @MainActor () -> [(window: AppWindow, height: CGFloat)]) {
        stop()
        guard AppWindows.canCapture else { return }
        work = Task {
            while !Task.isCancelled {
                let began = ContinuousClock.now
                for (window, height) in windows() where !Task.isCancelled {
                    // Elsewhere there is nothing new to see, unless the app still draws.
                    guard let number = window.number, window.place == .here || VideoWindows.shared.keeps(number) else { continue }
                    await WindowPictures.shared.follow(number, id: window.id, height: height)
                }
                let rest = Duration.milliseconds(80) - began.duration(to: .now)
                try? await Task.sleep(for: max(rest, .milliseconds(15)))
            }
        }
    }

    func stop() {
        work?.cancel()
        work = nil
    }
}
