import AppKit
import SwiftUI

extension View {
    /// Mouse wheel / two-finger scroll over this view nudges a 0…1 value
    /// (up = more). The scroll is consumed so a surrounding ScrollView
    /// doesn't move at the same time.
    /// `onEnd` fires once the scrolling pauses (e.g. to play a feedback tick).
    func scrollWheelAdjusts(_ value: Binding<Double>, onEnd: (() -> Void)? = nil) -> some View {
        background(ScrollWheelCatcher(onDelta: { delta in
            value.wrappedValue = min(max(value.wrappedValue + delta, 0), 1)
        }, onEnd: onEnd))
    }
}

private struct ScrollWheelCatcher: NSViewRepresentable {
    let onDelta: (Double) -> Void
    var onEnd: (() -> Void)?

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onDelta = onDelta
        view.onEnd = onEnd
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onDelta = onDelta
        view.onEnd = onEnd
    }

    final class CatcherView: NSView {
        var onDelta: ((Double) -> Void)?
        var onEnd: (() -> Void)?
        private var monitor: Any?
        private var endWork: DispatchWorkItem?
        /// Trackpads fire ~60–120 scroll events/s; writing the volume on each
        /// one queues up slow driver calls. Accumulate and apply at
        /// most every 30 ms, always ending on the latest total.
        private var accumulated: Double = 0
        private var flushScheduled = false

        // Never steals clicks from the slider drawn on top.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      !self.isHiddenOrHasHiddenAncestor else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point) else { return event }
                guard event.momentumPhase.isEmpty else { return nil }
                let up = ScrollWheelDirection.physicalDelta(event)
                guard up != 0 else { return nil }
                // Fine steps: ~1% per mouse-wheel notch, ~0.15% per trackpad point.
                let step = event.hasPreciseScrollingDeltas ? up * 0.0015 : up * 0.01
                self.accumulated += step
                if !self.flushScheduled {
                    self.flushScheduled = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                        guard let self else { return }
                        self.flushScheduled = false
                        let delta = self.accumulated
                        self.accumulated = 0
                        guard delta != 0 else { return }
                        MainActor.assumeIsolated { self.onDelta?(delta) }
                    }
                }
                // Scrolling paused for 0.25 s → treat as finished.
                self.endWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated { self?.onEnd?() }
                }
                self.endWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
                return nil
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

// MARK: - Stepped wheel (keyboard-like)

extension View {
    /// Wheel / two-finger scroll over this view in discrete steps:
    /// one mouse-wheel notch = one step, ~14 pt of trackpad travel = one step.
    /// `onStep(+1)` = up, `onStep(-1)` = down.
    func scrollWheelSteps(_ onStep: @escaping (Int) -> Void) -> some View {
        background(SteppedWheelCatcher(onStep: onStep))
    }
}

private struct SteppedWheelCatcher: NSViewRepresentable {
    let onStep: (Int) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onStep = onStep
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onStep = onStep
    }

    final class CatcherView: NSView {
        var onStep: ((Int) -> Void)?
        private var monitor: Any?
        private var accumulated: Double = 0
        private let trackpadStep: Double = 14

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      !self.isHiddenOrHasHiddenAncestor else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point) else { return event }
                guard event.momentumPhase.isEmpty else { return nil }
                if event.phase.contains(.began) { self.accumulated = 0 }

                let up = ScrollWheelDirection.physicalDelta(event)
                guard up != 0 else { return nil }

                if event.hasPreciseScrollingDeltas {
                    // Trackpad / Magic Mouse: a step per ~14 pt of finger travel.
                    if (self.accumulated > 0) != (up > 0) { self.accumulated = 0 }
                    self.accumulated += up
                    while abs(self.accumulated) >= self.trackpadStep {
                        let direction = self.accumulated > 0 ? 1 : -1
                        self.accumulated -= Double(direction) * self.trackpadStep
                        MainActor.assumeIsolated { self.onStep?(direction) }
                    }
                } else {
                    // Mouse wheel: one notch = one step.
                    MainActor.assumeIsolated { self.onStep?(up > 0 ? 1 : -1) }
                }
                return nil
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

// MARK: - Direction

enum ScrollWheelDirection {
    /// Positive = "more": fingers/wheel moving up, or fingers moving right.
    /// Uses whichever axis dominates, independent of natural scrolling.
    static func physicalDelta(_ event: NSEvent) -> Double {
        let dx = Double(event.scrollingDeltaX)
        let dy = Double(event.scrollingDeltaY)
        let inverted = event.isDirectionInvertedFromDevice
        if abs(dx) > abs(dy) {
            // Fingers right → more, left → less.
            return inverted ? dx : -dx
        }
        // Fingers / wheel up → more.
        return inverted ? -dy : dy
    }
}
