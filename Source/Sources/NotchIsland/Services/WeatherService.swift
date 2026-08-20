import CoreLocation
import Foundation

/// Weather chip data. LAZY PERMISSION: the location prompt fires when the
/// Weather widget is first enabled in Settings; fetches are throttled to one
/// per 15 minutes and only triggered when the island opens.
///
/// The Open-Meteo request below is the ONLY network call in the app (the
/// spec's explicit weather exception). No API key, no account.
@MainActor
final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var tempC: Double?
    @Published var symbol = "cloud"
    @Published var denied = false

    private let manager = CLLocationManager()
    private var enabled = false
    private var lastFetch = Date.distantPast

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        if on {
            refreshIfStale()
        } else {
            tempC = nil
            denied = false
        }
    }

    /// Called when the island opens; no-op if a fetch is fresh (<15 min).
    func refreshIfStale() {
        guard enabled, Date().timeIntervalSince(lastFetch) > 900 else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorized, .authorizedAlways:
            denied = false
            manager.requestLocation()
        default:
            denied = true
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch self.manager.authorizationStatus {
            case .authorized, .authorizedAlways:
                self.denied = false
                if self.enabled { self.manager.requestLocation() }
            case .denied, .restricted:
                self.denied = true
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let coordinate = location.coordinate
        Task { @MainActor in await self.fetch(coordinate) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    private func fetch(_ coordinate: CLLocationCoordinate2D) async {
        lastFetch = Date()
        guard let url = URL(string:
            "https://api.open-meteo.com/v1/forecast?latitude=\(coordinate.latitude)&longitude=\(coordinate.longitude)&current=temperature_2m,weather_code"
        ) else { return }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = root["current"] as? [String: Any],
              let temp = current["temperature_2m"] as? Double
        else { return }
        tempC = temp
        symbol = Self.symbol(for: current["weather_code"] as? Int ?? -1)
    }

    /// WMO weather codes → SF Symbols.
    private static func symbol(for code: Int) -> String {
        switch code {
        case 0: "sun.max.fill"
        case 1...3: "cloud.sun.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.fill"
        default: "cloud.fill"
        }
    }
}
