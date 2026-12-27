import EventKit
import SwiftUI

/// Compact closed-notch live activity: the next upcoming (or ongoing) event
/// today — calendar-colour dot, start time ("지금" once started), and a
/// clipped title. Renders nothing when there is no such event or calendar
/// access is missing, so the integrator can include it unconditionally.
///
/// Sized for a wing beside the physical notch (~28-36 pt tall).
struct CalendarNextEventWing: View {
    @ObservedObject private var manager = CalendarManager.shared

    var body: some View {
        if let event = manager.nextEvent, Self.isShowing(event) {
            // Same scale as the alerts: 12.5 semibold + 11 secondary, a
            // calendar-colour dot instead of a bar, title clipped as text.
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Circle()
                    .fill(Color(nsColor: event.calendar?.color ?? .systemBlue))
                    .frame(width: 6, height: 6)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                Text(timeText(for: event))
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
                Text(clippedForWing(event.title ?? "일정", limit: 12))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 4)
            .transition(.opacity.combined(with: .move(edge: .trailing)))
        }
    }

    /// Only surface the wing while an event is ongoing or starts within 45 min —
    /// a persistent all-day "next event" banner just eats menu bar space.
    /// Also used by the closed notch to reserve trailing padding.
    static func isShowing(_ event: EKEvent?) -> Bool {
        guard let start = event?.startDate else { return false }
        return start.timeIntervalSinceNow < 45 * 60
    }

    private func timeText(for event: EKEvent) -> String {
        guard let start = event.startDate else { return "" }
        if start <= Date() { return "지금" }
        return start.formatted(date: .omitted, time: .shortened)
    }
}
