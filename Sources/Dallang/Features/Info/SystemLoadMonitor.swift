import Combine
import Darwin
import Foundation

/// CPU and memory use for the open notch. Measures only while `run()` is
/// awaited by a visible view; nothing happens in the background.
@MainActor
final class SystemLoadMonitor: ObservableObject {
    static let shared = SystemLoadMonitor()

    /// 0...100, nil until measured.
    @Published private(set) var cpu: Int?
    @Published private(set) var memory: Int?

    private static let host = mach_host_self()

    private init() {}

    func run() async {
        var previous = Self.ticks()
        memory = Self.memoryPercent()
        // CPU use is the difference between two readings: a short first gap,
        // then every 2 s.
        var pause = Duration.milliseconds(500)
        while !Task.isCancelled {
            do { try await Task.sleep(for: pause) } catch { return }
            pause = .seconds(2)
            let now = Self.ticks()
            if let previous, let now, let value = Self.cpuPercent(from: previous, to: now), value != cpu { cpu = value }
            let used = Self.memoryPercent()
            if used != memory { memory = used }
            previous = now
        }
    }

    /// Ticks per state: [user, system, idle, nice]. The counters wrap around.
    nonisolated static func cpuPercent(from old: [UInt32], to new: [UInt32]) -> Int? {
        guard old.count == 4, new.count == 4 else { return nil }
        let delta = zip(new, old).map { UInt64($0 &- $1) }
        let total = delta.reduce(0, +)
        guard total > 0 else { return nil }
        return Int((Double(total - delta[2]) / Double(total) * 100).rounded())
    }

    private static func ticks() -> [UInt32]? {
        var info = host_cpu_load_info()
        let size = MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: size) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        return [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
    }

    /// "Memory used" as Activity Monitor counts it: app + wired + compressed.
    private static func memoryPercent() -> Int? {
        var info = vm_statistics64()
        let size = MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: size) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let app = max(Int64(info.internal_page_count) - Int64(info.purgeable_count), 0)
        let pages = app + Int64(info.wire_count) + Int64(info.compressor_page_count)
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        return min(max(Int((Double(pages) * Double(getpagesize()) / total * 100).rounded()), 0), 100)
    }
}
