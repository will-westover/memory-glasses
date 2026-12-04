import CoreLocation

struct TrailPoint: Encodable {
    let at: String
    let lat: Double
    let lon: Double
    let accuracyM: Double
}

struct Trail: Encodable {
    let points: [TrailPoint]
}

@MainActor
final class LocationTrail: NSObject, CLLocationManagerDelegate {
    static let shared = LocationTrail()
    static let stillHereSeconds = 60.0
    static let keptSeconds = 24.0 * 3600

    private let manager = CLLocationManager()
    private var waiting: [(number: Int, at: Date, point: TrailPoint)] = []
    private var kept = 0
    private var latest: CLLocation?
    private var lastPointAt = Date.distantPast
    private var sending = false
    private var started = false
    private var holders: Set<String> = []

    func start(for holder: String) {
        holders.insert(holder)

        guard !started else { return }

        started = true
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 25
        manager.pausesLocationUpdatesAutomatically = false
        manager.requestWhenInUseAuthorization()

        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.allowsBackgroundLocationUpdates = true
        }

        manager.startUpdatingLocation()
    }

    func stop(for holder: String) {
        holders.remove(holder)

        guard holders.isEmpty, started else { return }

        started = false
        latest = nil
        manager.allowsBackgroundLocationUpdates = false
        manager.stopUpdatingLocation()
    }

    func send() async {
        if started, let latest, Date().timeIntervalSince(lastPointAt) >= Self.stillHereSeconds {
            keep(latest, at: Date())
        }

        guard !sending, !waiting.isEmpty else { return }

        sending = true
        defer { sending = false }

        let batch = waiting
        let sentThrough = batch.last?.number ?? 0

        if (try? await API.current.sendLocations(Trail(points: batch.map(\.point)))) != nil {
            waiting.removeAll { $0.number <= sentThrough }
        }
    }

    private func keep(_ location: CLLocation, at: Date) {
        let point = TrailPoint(at: at.ISO8601Format(), lat: location.coordinate.latitude, lon: location.coordinate.longitude,
                               accuracyM: location.horizontalAccuracy)
        let oldest = Date().addingTimeInterval(-Self.keptSeconds)

        kept += 1
        waiting.removeAll { $0.at < oldest }
        waiting.append((kept, at, point))
        lastPointAt = at
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard self.started else { return }

            for location in locations where location.horizontalAccuracy >= 0 {
                self.latest = location
                self.keep(location, at: location.timestamp)
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.started else { return }

            if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
                manager.allowsBackgroundLocationUpdates = true
            }
        }
    }
}
