import Foundation

/// Keep-awake durations shared by the notch's scroll wheel and the settings
/// controls. `nil` minutes = no limit ("계속"); it sits below the shortest time.
enum AwakeTime {
    /// 15-minute steps up to 2 hours, 30 up to 6, then whole hours up to 12.
    static let stops: [Int] = Array(stride(from: 15, through: 120, by: 15))
        + Array(stride(from: 150, through: 360, by: 30))
        + Array(stride(from: 420, through: 720, by: 60))
    /// Longest time that can be typed in.
    static let longest = 1440

    /// Next stop up or down. Skips one that is less than 5 minutes away, so a
    /// running timer (88 minutes left) moves by a useful amount.
    static func step(_ current: Int?, _ direction: Int) -> Int? {
        if direction > 0 { return stops.first { $0 >= (current ?? 0) + 5 } ?? current }
        guard let current else { return nil }
        return stops.last { $0 <= current - 5 }
    }

    // MARK: Slider (0 = no limit, 1...stops.count = the stops)

    static var sliderRange: ClosedRange<Double> { 0...Double(stops.count) }

    static func position(_ minutes: Int?) -> Double {
        guard let minutes else { return 0 }
        guard let next = stops.firstIndex(where: { $0 >= minutes }) else { return Double(stops.count) }
        guard next > 0 else { return 1 }
        let low = stops[next - 1], high = stops[next]
        return Double(next) + Double(minutes - low) / Double(high - low)
    }

    static func minutes(at position: Double) -> Int? {
        let index = Int(min(max(position, 0), Double(stops.count)).rounded())
        return index == 0 ? nil : stops[index - 1]
    }

    // MARK: Text

    /// "45분", "2시간", "1시간 30분"
    static func label(_ minutes: Int?) -> String {
        guard let minutes else { return "계속" }
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest)분" }
        return rest == 0 ? "\(hours)시간" : "\(hours)시간 \(rest)분"
    }

    enum Entry: Equatable {
        case unlimited
        case minutes(Int)
    }

    /// "90", "90분", "1:30", "1시간 30분", "1.5시간", "1시간 반", "2h", "계속".
    static func parse(_ raw: String) -> Entry? {
        var text = raw.lowercased().filter { !$0.isWhitespace }
        if ["계속", "무제한"].contains(text) { return .unlimited }
        if text.hasSuffix("시간반") { text = String(text.dropLast()) + "30분" }

        let total: Double
        let clock = text.split(separator: ":", omittingEmptySubsequences: false)
        if clock.count == 2, let hours = number(clock[0]), let minutes = number(clock[1]), minutes < 60 {
            total = hours * 60 + minutes
        } else {
            var rest = Substring(text)
            var hours = 0.0
            for unit in ["시간", "hr", "h"] {
                guard let range = rest.range(of: unit) else { continue }
                guard let value = number(rest[..<range.lowerBound], decimal: true) else { return nil }
                hours = value
                rest = rest[range.upperBound...]
                if rest.isEmpty { return entry(hours * 60) }
                break
            }
            for unit in ["분", "min", "m"] where rest.hasSuffix(unit) {
                rest = rest.dropLast(unit.count)
                break
            }
            guard let minutes = number(rest) else { return nil }
            total = hours * 60 + minutes
        }
        return entry(total)
    }

    private static func entry(_ total: Double) -> Entry? {
        let minutes = min(total, Double(longest)).rounded()
        return minutes >= 1 ? .minutes(Int(minutes)) : nil
    }

    private static func number(_ text: Substring, decimal: Bool = false) -> Double? {
        guard !text.isEmpty, text.count <= 6,
              text.allSatisfy({ ("0"..."9").contains($0) || (decimal && $0 == ".") }) else { return nil }
        return Double(String(text))
    }
}
