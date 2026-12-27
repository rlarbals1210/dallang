import Combine
import CoreLocation
import Foundation

/// Weather for a place the user typed in. No location permission: Apple's
/// geocoder turns the name into coordinates, Open-Meteo returns the weather.
/// Nothing is requested unless the item is on and the notch is open.
@MainActor
final class WeatherService: ObservableObject {
    static let shared = WeatherService()

    struct Place: Codable, Equatable {
        var name: String
        var latitude: Double
        var longitude: Double
    }

    @Published private(set) var place: Place?
    @Published private(set) var reading: WeatherReading?
    @Published private(set) var searching = false
    @Published private(set) var message: String?

    private static let placeKey = "openNotch.weather.place"
    private let geocoder = CLGeocoder()
    private var lastAttempt = Date.distantPast
    private var loading = false

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        return URLSession(configuration: config)
    }()

    private init() {
        place = UserDefaults.standard.data(forKey: Self.placeKey)
            .flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
    }

    /// Hidden once it's too old to be "now".
    var current: WeatherReading? {
        reading.flatMap { Date().timeIntervalSince($0.fetchedAt) < 3 * 3600 ? $0 : nil }
    }

    func setPlace(_ query: String) async {
        let query = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !query.isEmpty, query != place?.name, !searching else { return }
        searching = true
        message = nil
        defer { searching = false }
        do {
            let found = try await geocoder.geocodeAddressString(query, in: nil, preferredLocale: Locale(identifier: "ko_KR"))
            guard let mark = found.first, let location = mark.location else {
                message = "‘\(query)’을(를) 찾지 못했어요."
                return
            }
            let name = mark.locality ?? mark.administrativeArea ?? mark.name ?? query
            let new = Place(name: name, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
            place = new
            reading = nil
            lastAttempt = .distantPast
            if let data = try? JSONEncoder().encode(new) { UserDefaults.standard.set(data, forKey: Self.placeKey) }
        } catch {
            let offline = (error as? CLError)?.code == .network
            message = offline ? "인터넷 연결을 확인해 주세요." : "‘\(query)’을(를) 찾지 못했어요."
            return
        }
        await refreshIfNeeded()
    }

    /// At most every 30 minutes; a failed try waits a minute.
    func refreshIfNeeded() async {
        guard let place, !loading else { return }
        if let reading, Date().timeIntervalSince(reading.fetchedAt) < 1800 { return }
        guard Date().timeIntervalSince(lastAttempt) > 60,
              let url = WeatherReading.url(latitude: place.latitude, longitude: place.longitude) else { return }
        lastAttempt = Date()
        loading = true
        let result = try? await Self.session.data(from: url)
        loading = false
        // The place changed while waiting: get the new one instead.
        guard self.place == place else { await refreshIfNeeded(); return }
        guard let (data, response) = result, (response as? HTTPURLResponse)?.statusCode == 200,
              let new = WeatherReading.parse(data) else { return }
        reading = new
    }
}
