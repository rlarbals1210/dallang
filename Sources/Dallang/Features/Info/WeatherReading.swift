import Foundation

/// Current weather from Open-Meteo's forecast API.
struct WeatherReading: Equatable {
    var temperature: Int
    var code: Int
    var isDay: Bool
    var fetchedAt: Date

    static func url(latitude: Double, longitude: Double) -> URL? {
        // About 1 km: enough for weather, no exact position.
        func rounded(_ value: Double) -> String {
            String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: rounded(latitude)),
            URLQueryItem(name: "longitude", value: rounded(longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
        ]
        return components?.url
    }

    static func parse(_ data: Data, now: Date = Date()) -> WeatherReading? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let current = root["current"] as? [String: Any],
              let temperature = (current["temperature_2m"] as? NSNumber)?.doubleValue,
              (-100...100).contains(temperature),
              let code = (current["weather_code"] as? NSNumber)?.intValue else { return nil }
        let day = (current["is_day"] as? NSNumber)?.intValue ?? 1
        return WeatherReading(temperature: Int(temperature.rounded()), code: code, isDay: day != 0, fetchedAt: now)
    }

    /// WMO weather codes.
    var symbol: String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    var text: String {
        switch code {
        case 0: return "맑음"
        case 1, 2: return "구름 조금"
        case 45, 48: return "안개"
        case 51...57: return "이슬비"
        case 61...67, 80...82: return "비"
        case 71...77, 85, 86: return "눈"
        case 95...99: return "뇌우"
        default: return "흐림"
        }
    }
}
