import Foundation
import SwiftUI

/// Warns in the notch when the startup disk runs low: once below 20 GB and
/// again below 10 GB. Re-arms after free space climbs back above 25 GB.
@MainActor
final class StorageMonitor {
    static let shared = StorageMonitor()
    static let enabledKey = "alerts.storage"

    private let warnBelow: Int64 = 20_000_000_000
    private let criticalBelow: Int64 = 10_000_000_000
    private let rearmAbove: Int64 = 25_000_000_000

    /// 0 = nothing announced, 1 = warning shown, 2 = critical shown.
    private var announcedLevel = 0
    private var timer: Timer?

    private init() {
        UserDefaults.standard.register(defaults: [Self.enabledKey: true])
    }

    func start() {
        guard timer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in
            MainActor.assumeIsolated { StorageMonitor.shared.check() }
        }
        t.tolerance = 60
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            StorageMonitor.shared.check()
        }
    }

    func check() {
        guard let free = Self.freeBytes() else { return }
        if free > rearmAbove { announcedLevel = 0 }
        let level = free < criticalBelow ? 2 : (free < warnBelow ? 1 : 0)
        guard level > announcedLevel else { return }
        announcedLevel = level
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }

        let gigabytes = Double(free) / 1_000_000_000
        NotchAlertCoordinator.shared.show(
            NotchAlert(
                style: .symbol("internaldrive.fill"),
                title: String(format: "저장 공간 %.0fGB 남음", gigabytes),
                detail: level == 2 ? "정리가 시급해요" : "정리가 필요해요",
                value: String(format: "%.0fGB", gigabytes),
                tint: level == 2 ? .red : .orange
            ),
            duration: 8
        )
    }

    private static func freeBytes() -> Int64? {
        let values = try? URL(fileURLWithPath: "/")
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}
