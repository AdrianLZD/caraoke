import CoreLocation

/// iOS deja de actualizar una Live Activity si la app solo sigue viva por audio.
/// Una sesión de ubicación de baja precisión lo evita, como en las apps de navegación.
/// Las posiciones se descartan: no se guardan ni se envían.
final class LocationKeepAlive: NSObject, CLLocationManagerDelegate {
    /// Avisa si falta el permiso de ubicación.
    var onDenied: (() -> Void)?

    private let manager = CLLocationManager()
    private var wanted = false

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.delegate = self
    }

    func start() {
        wanted = true
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            apply()
        }
    }

    func stop() {
        wanted = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    private func apply() {
        guard wanted else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
            manager.startUpdatingLocation()
        case .denied, .restricted:
            onDenied?()
        default:
            break
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { apply() }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
