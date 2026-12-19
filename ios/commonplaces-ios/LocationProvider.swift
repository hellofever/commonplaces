import CoreLocation

// Location for the locate button and the opening view. While the app is open (and
// location is allowed) it keeps a warm fix running, so Locate can act instantly on
// the latest position instead of waiting 1–3s for a fresh GPS fix.
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    enum Failure: Error { case denied, unavailable }

    private let manager = CLLocationManager()
    private var pending: [CheckedContinuation<CLLocation, Error>] = []
    private var authContinuation: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    private var isWarming = false

    /// Keep receiving updates while the app is in the foreground. Call on appear and
    /// when the app becomes active; no-op until location is allowed.
    func startWarming() {
        guard isAuthorized, !isWarming else { return }
        isWarming = true
        manager.distanceFilter = kCLDistanceFilterNone
        manager.startUpdatingLocation()
    }

    /// Stop updates when the app goes to the background.
    func stopWarming() {
        guard isWarming else { return }
        isWarming = false
        manager.stopUpdatingLocation()
    }

    /// The latest known fix if it's no older than `maxAge`, without waiting.
    func recent(maxAge: TimeInterval) -> CLLocation? {
        guard isAuthorized, let cached = manager.location,
              -cached.timestamp.timeIntervalSinceNow <= maxAge else { return nil }
        return cached
    }

    var isAuthorized: Bool {
        [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
    }

    /// A fresh fix, or a cached one no older than `maxAge`. Throws on denial or timeout.
    func location(timeout: TimeInterval, maxAge: TimeInterval = 0) async throws -> CLLocation {
        if manager.authorizationStatus == .notDetermined {
            await withCheckedContinuation { authContinuation = $0; manager.requestWhenInUseAuthorization() }
        }
        guard isAuthorized else { throw Failure.denied }
        startWarming()
        if maxAge > 0, let cached = recent(maxAge: maxAge) {
            return cached
        }
        let timeoutTask = Task { [weak self] in
            try await Task.sleep(for: .seconds(timeout))
            self?.finish(.failure(Failure.unavailable))
        }
        defer { timeoutTask.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending.append(continuation)
            // While warming, the next update resolves it (requestLocation shouldn't run
            // alongside continuous updates).
            if !isWarming { manager.requestLocation() }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard manager.authorizationStatus != .notDetermined else { return }
            startWarming()
            authContinuation?.resume()
            authContinuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in finish(.success(location)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in finish(.failure(Failure.unavailable)) }
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        let waiting = pending
        pending = []
        waiting.forEach { $0.resume(with: result) }
    }
}
