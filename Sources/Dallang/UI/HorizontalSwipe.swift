import AppKit
import SwiftUI

/// One trackpad gesture → at most one step sideways. Decides early whether the
/// gesture is horizontal, so scrolling a list never switches.
struct SwipeTracker {
    private var x = 0.0
    private var y = 0.0
    private var horizontal: Bool?
    private var fired = false

    mutating func begin() { self = SwipeTracker() }

    /// +1 = next (content moves left), -1 = previous.
    mutating func move(dx: Double, dy: Double) -> Int? {
        guard !fired else { return nil }
        x += dx
        // Scrolling: only the recent speed counts, so the lead fades when the fingers slow down.
        y = (horizontal == false ? y * 0.8 : y) + dy
        if horizontal == nil {
            guard abs(x) + abs(y) >= 10 else { return nil }
            horizontal = abs(x) > abs(y) * 2
        }
        guard horizontal == true, abs(x) >= 40 else { return nil }
        fired = true
        return x < 0 ? 1 : -1
    }

    /// How far the content leans with the fingers: sideways until the tab
    /// changes, or a few points ahead of the list while scrolling.
    var pull: CGSize {
        switch horizontal {
        case true?: return CGSize(width: fired ? 0 : Self.rubber(x, limit: 36), height: 0)
        case false?: return CGSize(width: 0, height: Self.rubber(y, limit: 12))
        case nil: return .zero
        }
    }

    /// Follows at first, then resists; never reaches the limit.
    private static func rubber(_ distance: Double, limit: Double) -> Double {
        distance * limit / (abs(distance) + limit)
    }
}

extension View {
    /// `onPull` gets `.zero` when the fingers let go.
    func horizontalSwipe(_ onSwipe: @escaping (Int) -> Void, onPull: @escaping (CGSize) -> Void) -> some View {
        background(SwipeCatcher(onSwipe: onSwipe, onPull: onPull))
    }
}

private struct SwipeCatcher: NSViewRepresentable {
    let onSwipe: (Int) -> Void
    let onPull: (CGSize) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onSwipe = onSwipe
        view.onPull = onPull
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onSwipe = onSwipe
        view.onPull = onPull
    }

    final class CatcherView: NSView {
        var onSwipe: ((Int) -> Void)?
        var onPull: ((CGSize) -> Void)?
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
                let step = self.tracker.move(dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY))
                let ended = !event.phase.isDisjoint(with: [.ended, .cancelled])
                if ended { self.tracking = false }
                let pull = ended ? .zero : self.tracker.pull
                MainActor.assumeIsolated {
                    if let step { self.onSwipe?(step) }
                    self.onPull?(pull)
                }
                return event
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
