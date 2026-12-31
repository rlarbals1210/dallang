import Darwin
import Foundation
import IOKit

/// GPU use, chip temperature and network traffic. Asking the sensors takes a
/// few milliseconds, so it happens here and not on the main thread.
actor SystemSensors {
    static let shared = SystemSensors()

    // MARK: GPU

    /// 0...100, as the graphics driver reports it.
    func gpuPercent() -> Int? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var busiest: Int?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let property = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)
            guard let statistics = property?.takeRetainedValue() as? [String: Any],
                  let use = (statistics["Device Utilization %"] as? NSNumber)?.intValue else { continue }
            busiest = max(busiest ?? 0, min(max(use, 0), 100))
        }
        return busiest
    }

    // MARK: Temperature

    /// macOS has no public way to read the sensors. Without these calls the
    /// temperature simply stays "—".
    private struct SensorCalls {
        typealias Create = @convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?
        typealias SetMatching = @convention(c) (UnsafeMutableRawPointer, CFDictionary) -> Int32
        typealias CopyServices = @convention(c) (UnsafeMutableRawPointer) -> UnsafeMutableRawPointer?
        typealias CopyProperty = @convention(c) (AnyObject, CFString) -> UnsafeMutableRawPointer?
        typealias CopyEvent = @convention(c) (AnyObject, Int64, Int32, Int64) -> UnsafeMutableRawPointer?
        typealias FloatValue = @convention(c) (UnsafeMutableRawPointer, Int32) -> Double

        let create: Create
        let setMatching: SetMatching
        let copyServices: CopyServices
        let copyProperty: CopyProperty
        let copyEvent: CopyEvent
        let floatValue: FloatValue

        init?() {
            guard let library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
                  let create = dlsym(library, "IOHIDEventSystemClientCreate"),
                  let setMatching = dlsym(library, "IOHIDEventSystemClientSetMatching"),
                  let copyServices = dlsym(library, "IOHIDEventSystemClientCopyServices"),
                  let copyProperty = dlsym(library, "IOHIDServiceClientCopyProperty"),
                  let copyEvent = dlsym(library, "IOHIDServiceClientCopyEvent"),
                  let floatValue = dlsym(library, "IOHIDEventGetFloatValue") else { return nil }
            self.create = unsafeBitCast(create, to: Create.self)
            self.setMatching = unsafeBitCast(setMatching, to: SetMatching.self)
            self.copyServices = unsafeBitCast(copyServices, to: CopyServices.self)
            self.copyProperty = unsafeBitCast(copyProperty, to: CopyProperty.self)
            self.copyEvent = unsafeBitCast(copyEvent, to: CopyEvent.self)
            self.floatValue = unsafeBitCast(floatValue, to: FloatValue.self)
        }
    }

    private let calls = SensorCalls()
    /// Kept for the whole run: the services stop answering without it.
    private var client: UnsafeMutableRawPointer?
    private var chipSensors: [AnyObject]?

    /// Average of the processor's own sensors, in °C.
    func temperature() -> Int? {
        guard let calls else { return nil }
        if chipSensors == nil { chipSensors = findChipSensors(calls) }
        let temperatureEvent: Int64 = 15
        let readings = (chipSensors ?? []).compactMap { sensor -> Double? in
            guard let event = calls.copyEvent(sensor, temperatureEvent, 0, 0) else { return nil }
            defer { Unmanaged<AnyObject>.fromOpaque(event).release() }
            return calls.floatValue(event, Int32(temperatureEvent << 16))
        }
        return Self.average(readings)
    }

    private func findChipSensors(_ calls: SensorCalls) -> [AnyObject] {
        if client == nil { client = calls.create(kCFAllocatorDefault) }
        guard let client else { return [] }
        // Apple's own page for temperature sensors.
        _ = calls.setMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        guard let copied = calls.copyServices(client) else { return [] }
        let services = Unmanaged<CFArray>.fromOpaque(copied).takeRetainedValue() as NSArray as [AnyObject]
        return services.filter { service in
            guard let property = calls.copyProperty(service, "Product" as CFString),
                  let name = Unmanaged<AnyObject>.fromOpaque(property).takeRetainedValue() as? String else { return false }
            return Self.isChipSensor(name)
        }
    }

    /// "PMU tdie3", and "pACC MTR Temp Sensor5" on the first Apple chips. The
    /// rest are the battery, the storage and calibration values.
    static func isChipSensor(_ name: String) -> Bool {
        name.contains("tdie") || name.contains("ACC MTR Temp")
    }

    /// Sleeping sensors answer 0 or nonsense.
    static func average(_ readings: [Double]) -> Int? {
        let real = readings.filter { $0 > 5 && $0 < 130 }
        guard !real.isEmpty else { return nil }
        return Int((real.reduce(0, +) / Double(real.count)).rounded())
    }

    // MARK: Network

    /// Bytes since start-up per Wi-Fi or cable connection. The counters are 32
    /// bits and wrap around.
    struct Traffic: Equatable {
        var received: UInt32
        var sent: UInt32
    }

    func traffic() -> [String: Traffic] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [:] }
        defer { freeifaddrs(first) }
        var result: [String: Traffic] = [:]
        var next = first
        while let entry = next?.pointee {
            next = entry.ifa_next
            let name = String(cString: entry.ifa_name)
            // Only the real connections: a VPN's traffic runs through one of them too.
            guard name.hasPrefix("en"), let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  let data = entry.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            result[name] = Traffic(received: data.ifi_ibytes, sent: data.ifi_obytes)
        }
        return result
    }

    /// Bytes per second between two readings.
    static func speed(from old: [String: Traffic], to new: [String: Traffic], seconds: Double) -> (down: Double, up: Double) {
        guard seconds > 0 else { return (0, 0) }
        var down = 0.0, up = 0.0
        for (name, now) in new {
            guard let before = old[name] else { continue }
            // A counter that starts over looks like almost 4 GB.
            let received = now.received &- before.received, sent = now.sent &- before.sent
            if received < 3_000_000_000 { down += Double(received) }
            if sent < 3_000_000_000 { up += Double(sent) }
        }
        return (down / seconds, up / seconds)
    }

    static func speedText(_ bytesPerSecond: Double) -> String {
        switch bytesPerSecond {
        case ..<1_000: return "0KB"
        case ..<999_500: return "\(Int((bytesPerSecond / 1_000).rounded()))KB"
        case ..<99_950_000: return String(format: "%.1fMB", bytesPerSecond / 1_000_000)
        default: return String(format: "%.0fMB", bytesPerSecond / 1_000_000)
        }
    }
}
