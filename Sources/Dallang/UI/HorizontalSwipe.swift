import AppKit
import SwiftUI

/// How far things follow the fingers: `lean` in points for the content, `turn`
/// in tabs for the titles (0.5 = halfway to the next one).
struct SwipePull: Equatable {
    var lean = CGSize.zero
    var turn = 0.0
    static let zero = SwipePull()
}

/// One trackpad gesture → at most one tab, decided when the fingers let go.
/// Finds out early whether the gesture is horizontal, so scrolling a list never
/// switches.
struct SwipeTracker {
    private var x = 0.0
    private var y = 0.0
    private var horizontal: Bool?

    mutating func begin() { self = SwipeTracker() }

    mutating func move(dx: Double, dy: Double) {
        x += dx
        // Scrolling: only the recent speed counts, so the lead fades when the fingers slow down.
        y = (horizontal == false ? y * 0.8 : y) + dy
        if horizontal == nil, abs(x) + abs(y) >= 10 {
            horizontal = abs(x) > abs(y) * 2
        }
    }

    /// On letting go: +1 = next (content moves left), -1 = previous, 0 = back in place.
    var step: Int {
        guard horizontal == true, abs(x) >= 40 else { return 0 }
        return x < 0 ? 1 : -1
    }

    var pull: SwipePull {
        switch horizontal {
        case true?:
            return SwipePull(lean: CGSize(width: Self.rubber(x, limit: 36), height: 0),
                             turn: min(max(-x / 150, -1), 1))
        case false?:
            // A few points ahead of the list.
            return SwipePull(lean: CGSize(width: 0, height: Self.rubber(y, limit: 12)))
        case nil: return .zero
        }
    }

    /// Follows at first, then resists; never reaches the limit.
    private static func rubber(_ distance: Double, limit: Double) -> Double {
        distance * limit / (abs(distance) + limit)
    }
}

extension View {
    /// `onRelease` gets the step (or 0) once the fingers let go.
    func horizontalSwipe(onPull: @escaping (SwipePull) -> Void, onRelease: @escaping (Int) -> Void) -> some View {
        background(SwipeCatcher(onPull: onPull, onRelease: onRelease))
    }
}

private struct SwipeCatcher: NSViewRepresentable {
    let onPull: (SwipePull) -> Void
    let onRelease: (Int) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onRelease = onRelease
        view.onPull = onPull
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onRelease = onRelease
        view.onPull = onPull
    }

    final class CatcherView: NSView {
        var onPull: ((SwipePull) -> Void)?
        var onRelease: ((Int) -> Void)?
        private var monitor: Any?
        private var tracker = SwipeTracker()
        private var tracking = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            // Only watches: every event still reaches the list underneath.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      event.hasPreciseScrollingDeltas, !event.phase.isEmpty else { return event }
                if event.phase.contains(.began) {
                    self.tracker.begin()
                    self.tracking = self.bounds.contains(self.convert(event.locationInWindow, from: nil))
                }
                // Followed to its end even if the pointer leaves, so the content always springs back.
                guard self.tracking else { return event }
                self.tracker.move(dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY))
                let cancelled = event.phase.contains(.cancelled)
                let ended = cancelled || event.phase.contains(.ended)
                if ended { self.tracking = false }
                let pull = self.tracker.pull, step = cancelled ? 0 : self.tracker.step
                MainActor.assumeIsolated {
                    if ended { self.onRelease?(step) } else { self.onPull?(pull) }
                }
                return event
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
