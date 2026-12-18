import CoreLocation

// One-shot location fixes for the locate button and the opening view.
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

    var isAuthorized: Bool {
        [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
    }

    /// A fresh fix, or a cached one no older than `maxAge`. Throws on denial or timeout.
    func location(timeout: TimeInterval, maxAge: TimeInterval = 0) async throws -> CLLocation {
        if manager.authorizationStatus == .notDetermined {
            await withCheckedContinuation { authContinuation = $0; manager.requestWhenInUseAuthorization() }
        }
        guard isAuthorized else { throw Failure.denied }
        if maxAge > 0, let cached = manager.location, -cached.timestamp.timeIntervalSinceNow <= maxAge {
            return cached
        }
        let timeoutTask = Task { [weak self] in
            try await Task.sleep(for: .seconds(timeout))
            self?.finish(.failure(Failure.unavailable))
        }
        defer { timeoutTask.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending.append(continuation)
            manager.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard manager.authorizationStatus != .notDetermined else { return }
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
