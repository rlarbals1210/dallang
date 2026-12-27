import AppKit
import Combine
import CoreLocation

/// Weather where the Mac is. The position is asked from macOS only while the
/// item is on and the notch is open, is rounded to about 1 km before it goes
/// to Open-Meteo, and is never stored.
@MainActor
final class WeatherService: NSObject, ObservableObject {
    static let shared = WeatherService()

    enum Access { case notAsked, denied, allowed }

    @Published private(set) var access = Access.notAsked
    @Published private(set) var reading: WeatherReading?
    /// macOS could not tell where the Mac is (Wi-Fi off, for example).
    @Published private(set) var locationFailed = false

    private let locator = CLLocationManager()
    private var lastAttempt = Date.distantPast
    private var loading = false

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        return URLSession(configuration: config)
    }()

    private override init() {
        super.init()
        // Earlier versions kept a city the user typed in.
        UserDefaults.standard.removeObject(forKey: "openNotch.weather.place")
        locator.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        locator.delegate = self
        updateAccess()
    }

    /// Hidden once it's too old to be "now".
    var current: WeatherReading? {
        reading.flatMap { Date().timeIntervalSince($0.fetchedAt) < 3 * 3600 ? $0 : nil }
    }

    // MARK: Permission

    /// The macOS prompt the first time; System Settings after a "no".
    func requestAccess() {
        updateAccess()
        switch access {
        case .notAsked: locator.requestWhenInUseAuthorization()
        case .denied:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                NSWorkspace.shared.open(url)
            }
        case .allowed: break
        }
    }

    private func updateAccess() {
        let new: Access
        switch locator.authorizationStatus {
        case .notDetermined: new = .notAsked
        case .denied, .restricted: new = .denied
        default: new = .allowed
        }
        guard new != access else { return }
        access = new
        lastAttempt = .distantPast
        if new != .allowed { reading = nil }
    }

    // MARK: Loading

    /// At most every 30 minutes; a failed try waits a minute.
    func refreshIfNeeded() {
        let waited = Date().timeIntervalSince(lastAttempt)
        // A lost answer must not stop the weather for good.
        guard access == .allowed, waited > (loading ? 120 : 60) else { return }
        if let reading, Date().timeIntervalSince(reading.fetchedAt) < 1800 { return }
        lastAttempt = Date()
        loading = true
        locator.requestLocation() // answers exactly once, with a position or an error
    }

    private func located(latitude: Double, longitude: Double) async {
        guard loading else { return }
        defer { loading = false }
        locationFailed = false
        guard let url = WeatherReading.url(latitude: latitude, longitude: longitude),
              let (data, response) = try? await Self.session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let new = WeatherReading.parse(data), access == .allowed else { return }
        reading = new
    }
}

// CLLocationManager answers on the thread that made it: the main one.
extension WeatherService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { updateAccess() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let position = locations.last?.coordinate else { return }
        let latitude = position.latitude, longitude = position.longitude
        Task { @MainActor in await self.located(latitude: latitude, longitude: longitude) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            loading = false
            locationFailed = access == .allowed
        }
    }
}
