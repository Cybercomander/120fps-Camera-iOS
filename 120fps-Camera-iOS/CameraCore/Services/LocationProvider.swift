import AVFoundation
import CoreLocation
import ImageIO

/// Ubicación para fotos y videos. Se incrusta en el archivo, así que se conserva aunque la captura quede pendiente. Patrón Singleton.
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    static let shared = LocationProvider()
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<Void, Never>?

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    var isAuthorized: Bool { [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) }

    /// Pide el permiso si hace falta y empieza a ubicar. Devuelve si se puede usar.
    func start() async -> Bool {
        if manager.authorizationStatus == .notDetermined {
            guard waiting == nil else { return false }
            await withCheckedContinuation { waiting = $0; manager.requestWhenInUseAuthorization() }
        }
        resume()
        return isAuthorized
    }

    /// Sigue ubicando solo si ya hay permiso, sin pedirlo.
    func resume() { if isAuthorized { manager.startUpdatingLocation() } }
    func stop() { manager.stopUpdatingLocation() }

    /// Última ubicación, si es reciente: una anterior marcaría otro lugar.
    var current: CLLocation? { manager.location.flatMap { $0.timestamp.timeIntervalSinceNow > -300 ? $0 : nil } }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != .notDetermined else { return }
        waiting?.resume()
        waiting = nil
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}

nonisolated extension CLLocation {
    /// Diccionario GPS de EXIF.
    var photoMetadata: [String: Any] {
        [kCGImagePropertyGPSDictionary as String: [
            kCGImagePropertyGPSLatitude as String: abs(coordinate.latitude),
            kCGImagePropertyGPSLatitudeRef as String: coordinate.latitude < 0 ? "S" : "N",
            kCGImagePropertyGPSLongitude as String: abs(coordinate.longitude),
            kCGImagePropertyGPSLongitudeRef as String: coordinate.longitude < 0 ? "W" : "E",
        ] as [String: Any]]
    }

    /// Marca QuickTime en formato ISO 6709, por ejemplo `+19.4326-099.1332/`.
    var movieMetadata: AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataLocationISO6709
        // Sin `locale`, que cambia los ceros de relleno por espacios y vuelve ilegible la marca.
        item.value = String(format: "%+08.4f%+09.4f/", coordinate.latitude, coordinate.longitude) as NSString
        item.dataType = kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String
        return item
    }
}
