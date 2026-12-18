import MapKit
import SwiftUI

// SwiftUI's own `Map` has no marker clustering, so the map is UIKit's MKMapView
// wrapped for SwiftUI. Everything around it (controls, sheets) stays SwiftUI.
struct RestaurantMapView: UIViewRepresentable {
    let restaurants: [Restaurant]
    let destination: Destination?
    let clusteringEnabled: Bool
    var selectedID: UUID?
    // Height of whatever covers the bottom of the map (the place card), so a focused
    // pin lands in the middle of the space above it.
    var bottomInset: CGFloat = 0
    // Height of the place card, used when focusing a pin even before the card is up.
    var cardHeight: CGFloat = 0
    // Bump to re-centre on the selected place (the card's locate button).
    var focusRequest = 0
    var command: MapCommand?
    var showsUserLocation = false
    var style = MapStyleChoice.map
    var onSelect: (UUID?) -> Void = { _ in }
    var onUserMove: () -> Void = {}
    /// Called once MapKit has drawn real tiles for the current destination.
    var onRendered: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsCompass = false
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsBuildings = false
        map.preferredConfiguration = MapLook.standard()
        // Apple's own POIs stay visible but can't be tapped (web: clickableIcons=false).
        map.selectableMapFeatures = []
        map.register(RestaurantPinView.self, forAnnotationViewWithReuseIdentifier: RestaurantPinView.reuseID)
        map.register(ClusterView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.setClustering(clusteringEnabled, on: map)
        context.coordinator.sync(restaurants: restaurants, on: map)
        context.coordinator.recenterIfDestinationChanged(destination, on: map)
        context.coordinator.applySelection(on: map)
        context.coordinator.run(command, on: map)
        if map.showsUserLocation != showsUserLocation { map.showsUserLocation = showsUserLocation }
        context.coordinator.apply(style, on: map)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: RestaurantMapView?
        private var appliedSelection: UUID?
        private var appliedFocusRequest = 0
        private var lastCommandID: UUID?
        private var appliedStyle = MapStyleChoice.map

        func apply(_ style: MapStyleChoice, on map: MKMapView) {
            guard style != appliedStyle else { return }
            appliedStyle = style
            map.preferredConfiguration = style == .satellite ? MKImageryMapConfiguration() : MapLook.standard()
        }

        func run(_ command: MapCommand?, on map: MKMapView) {
            guard let command, command.id != lastCommandID else { return }
            lastCommandID = command.id
            let bottom = (parent?.bottomInset ?? 0)
            switch command.kind {
            case .center(let coordinate):
                map.setCenter(coordinate, animated: true)
            case .fitCircle(let center, let radius):
                let region = MKCoordinateRegion(center: center, latitudinalMeters: radius * 2, longitudinalMeters: radius * 2)
                var rect = MapZoom.mapRect(region)
                rect = MapZoom.clamp(rect, maxZoom: MapZoom.fitMax, in: map)
                map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 100, left: 32, bottom: bottom + 120, right: 32), animated: true)
            case .fitPins:
                let pins = Array(annotationsByID.values)
                guard !pins.isEmpty else { return }
                var rect = pins.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: .init())) }
                rect = MapZoom.clamp(rect, maxZoom: MapZoom.fitMax, in: map)
                map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 100, left: 32, bottom: bottom + 120, right: 32), animated: true)
            case .resetToAllPins(let fallback):
                let pins = Array(annotationsByID.values)
                guard !pins.isEmpty else {
                    if let fallback {
                        map.setRegion(MapZoom.region(center: fallback, zoom: MapZoom.destination, in: map), animated: false)
                    }
                    return
                }
                var rect = pins.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: .init())) }
                rect = MapZoom.clamp(rect, maxZoom: MapZoom.fitMax, minZoom: MapZoom.resetMin, in: map)
                map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 100, left: 32, bottom: bottom + 120, right: 32), animated: false)
            }
        }

        func applySelection(on map: MKMapView) {
            guard let parent else { return }
            let wanted = parent.selectedID
            if wanted != appliedSelection {
                appliedSelection = wanted
                let current = map.selectedAnnotations.compactMap { $0 as? RestaurantAnnotation }
                for a in current where a.id != wanted { map.deselectAnnotation(a, animated: true) }
                if let wanted, let annotation = annotationsByID[wanted] {
                    if !current.contains(where: { $0.id == wanted }) {
                        map.selectAnnotation(annotation, animated: true)
                    }
                    focus(on: annotation, map: map)
                }
            }
            if parent.focusRequest != appliedFocusRequest {
                appliedFocusRequest = parent.focusRequest
                if let wanted, let annotation = annotationsByID[wanted] {
                    focus(on: annotation, map: map)
                }
            }
        }

        // Zoom 16 on the pin, with the pin centred in the visible space above the card.
        private func focus(on annotation: RestaurantAnnotation, map: MKMapView) {
            let rect = MapZoom.mapRect(center: annotation.coordinate, zoom: MapZoom.focus, in: map)
            let mapPointsPerScreenPoint = rect.width / max(map.bounds.width, 1)
            // Centre the pin in the open space between the notch/status bar and the card:
            // move the map's centre down by half the difference of the two insets.
            let topInset = map.safeAreaInsets.top
            let shiftPoints = Double((parent?.cardHeight ?? 0) - topInset) / 2
            let shift = shiftPoints * mapPointsPerScreenPoint
            let moved = MKMapRect(x: rect.origin.x, y: rect.origin.y + shift, width: rect.width, height: rect.height)
            map.setVisibleMapRect(moved, animated: true)
        }

        func mapView(_ mapView: MKMapView, didDeselect annotation: MKAnnotation) {
            guard annotation is RestaurantAnnotation else { return }
            // Selecting another pin deselects the old one first; only report a real clear.
            DispatchQueue.main.async { [weak self] in
                guard let self, mapView.selectedAnnotations.isEmpty else { return }
                appliedSelection = nil
                parent?.onSelect(nil)
            }
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            let dragging = mapView.subviews.first?.gestureRecognizers?.contains {
                $0.state == .began || $0.state == .changed
            } ?? false
            if dragging { parent?.onUserMove() }
        }
        private var annotationsByID: [UUID: RestaurantAnnotation] = [:]
        private var centeredDestinationID: UUID?
        private var needsFitToPins = false
        private var clusteringEnabled = true

        // MapKit only re-clusters when annotations are re-added, so a toggle re-adds them all.
        func setClustering(_ enabled: Bool, on map: MKMapView) {
            guard enabled != clusteringEnabled else { return }
            clusteringEnabled = enabled
            let all = Array(annotationsByID.values)
            map.removeAnnotations(all)
            map.addAnnotations(all)
        }

        // Add/remove only what changed, so existing pins don't flicker on every refresh.
        func sync(restaurants: [Restaurant], on map: MKMapView) {
            let wanted = Dictionary(
                restaurants.compactMap { r in RestaurantAnnotation(r).map { (r.id, $0) } },
                uniquingKeysWith: { first, _ in first }
            )
            let removed = annotationsByID.filter { id, old in wanted[id].map { !$0.looksSame(as: old) } ?? true }
            map.removeAnnotations(Array(removed.values))
            removed.keys.forEach { annotationsByID[$0] = nil }

            let added = wanted.filter { annotationsByID[$0.key] == nil }
            map.addAnnotations(Array(added.values))
            annotationsByID.merge(added) { _, new in new }

            if needsFitToPins && !annotationsByID.isEmpty {
                needsFitToPins = false
                map.showAnnotations(Array(annotationsByID.values), animated: false)
            }
        }

        private var renderedDestinationID: UUID?

        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
            guard fullyRendered, let destination = parent?.destination,
                  renderedDestinationID != destination.id else { return }
            renderedDestinationID = destination.id
            LaunchTimer.mark("map tiles rendered")
            parent?.onRendered()
            if let center = destination.coordinate {
                MapSnapshot.makeIfMissing(
                    for: destination,
                    size: mapView.bounds.size,
                    dark: mapView.traitCollection.userInterfaceStyle == .dark,
                    region: MapZoom.region(center: center, zoom: MapZoom.destination, in: mapView)
                )
            }
        }

        func recenterIfDestinationChanged(_ destination: Destination?, on map: MKMapView) {
            guard let destination, destination.id != centeredDestinationID else { return }
            centeredDestinationID = destination.id
            renderedDestinationID = nil
            if let lat = destination.lat, let lng = destination.lng {
                let center = CLLocationCoordinate2D(latitude: lat, longitude: lng)
                map.setRegion(MapZoom.region(center: center, zoom: MapZoom.destination, in: map), animated: false)
            } else {
                needsFitToPins = true
            }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKClusterAnnotation {
                let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier, for: annotation)
                (view as? ClusterView)?.onTap = { [weak self, weak mapView] in
                    guard let self, let mapView, let cluster = view.annotation as? MKClusterAnnotation else { return }
                    self.mapView(mapView, didSelect: cluster)
                }
                return view
            }
            guard let annotation = annotation as? RestaurantAnnotation else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: RestaurantPinView.reuseID, for: annotation)
            view.clusteringIdentifier = clusteringEnabled ? "restaurant" : nil
            (view as? RestaurantPinView)?.onTap = { [weak mapView] in
                guard let mapView, let annotation = view.annotation else { return }
                mapView.selectAnnotation(annotation, animated: true)
            }
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            if let pin = annotation as? RestaurantAnnotation {
                if pin.id != appliedSelection {
                    appliedSelection = pin.id
                    focus(on: pin, map: mapView)
                    parent?.onSelect(pin.id)
                }
                return
            }
            guard let cluster = annotation as? MKClusterAnnotation else { return }
            mapView.deselectAnnotation(cluster, animated: false)
            // Our instant tap already zoomed; ignore MapKit's own (delayed) selection of it.
            if -lastClusterZoom.timeIntervalSinceNow < 0.6 { return }
            lastClusterZoom = .now
            pendingSpread = Spread(
                origin: cluster.coordinate,
                memberIDs: Set(cluster.memberAnnotations.compactMap { ($0 as? RestaurantAnnotation)?.id })
            )
            zoom(into: cluster, on: mapView)
        }

        // Pins from a tapped cluster slide out from the bubble's spot (scale 0.4 → 1)
        // instead of MapKit's default fade-in.
        private struct Spread {
            let origin: CLLocationCoordinate2D
            let memberIDs: Set<UUID>
        }
        private var pendingSpread: Spread?
        private var lastClusterZoom = Date.distantPast
        static let clusterZoomDuration = 0.3
        static let spreadDuration = 0.12

        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            for view in views {
                view.layer.removeAnimation(forKey: "opacity")
                view.alpha = 1
            }
            guard let spread = pendingSpread, !UIAccessibility.isReduceMotionEnabled else { return }
            let origin = mapView.convert(spread.origin, toPointTo: mapView)
            for view in views {
                guard let pin = view.annotation as? RestaurantAnnotation,
                      spread.memberIDs.contains(pin.id) else { continue }
                let target = mapView.convert(pin.coordinate, toPointTo: mapView)
                view.transform = CGAffineTransform(translationX: origin.x - target.x, y: origin.y - target.y)
                    .scaledBy(x: 0.4, y: 0.4)
                UIView.animate(withDuration: Self.spreadDuration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    view.transform = .identity
                }
            }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            // Members can appear a moment after the zoom settles, so give them a beat.
            guard pendingSpread != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.pendingSpread = nil
            }
        }

        // Zoom until the cluster's members can show as separate pins, centred on the
        // cluster, capped at zoom 17 and never zooming out (web: cluster tap).
        private func zoom(into cluster: MKClusterAnnotation, on map: MKMapView) {
            let membersRect = cluster.memberAnnotations.reduce(MKMapRect.null) { rect, member in
                rect.union(MKMapRect(origin: MKMapPoint(member.coordinate), size: MKMapSize(width: 0, height: 0)))
            }
            let maxZoomRect = MapZoom.mapRect(center: cluster.coordinate, zoom: MapZoom.clusterMax, in: map)
            let current = map.visibleMapRect
            // Pad the members' bounds so edge pins don't sit under the screen edge.
            var width = max(membersRect.width * 1.6, maxZoomRect.width)
            var height = max(membersRect.height * 1.6, maxZoomRect.height)
            if width >= current.width && height >= current.height {
                width = current.width / 2
                height = current.height / 2
            }
            // MapKit's own animated zoom runs ~1s with no way to set its length, and the
            // pins only split near its end. Animating the camera ourselves keeps it snappy.
            let scale = max(width / current.width, height / current.height)
            let camera = MKMapCamera(
                lookingAtCenter: cluster.coordinate,
                fromDistance: map.camera.centerCoordinateDistance * scale,
                pitch: 0,
                heading: 0
            )
            UIView.animate(withDuration: Self.clusterZoomDuration, delay: 0, options: .curveEaseInOut) {
                map.camera = camera
            }
        }
    }
}

final class RestaurantAnnotation: NSObject, MKAnnotation {
    let id: UUID
    let coordinate: CLLocationCoordinate2D
    let title: String?
    let hue: String?
    let icon: String?

    init?(_ restaurant: Restaurant) {
        guard let lat = restaurant.lat, let lng = restaurant.lng else { return nil }
        id = restaurant.id
        coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
        title = restaurant.name
        hue = restaurant.primaryTag?.color
        icon = restaurant.primaryTag?.icon
    }

    func looksSame(as other: RestaurantAnnotation) -> Bool {
        title == other.title && hue == other.hue && icon == other.icon
            && coordinate.latitude == other.coordinate.latitude
            && coordinate.longitude == other.coordinate.longitude
    }
}

// MapKit has no zoom levels; these convert the web's Google zoom numbers into a
// visible span so both apps frame places the same way.
enum MapZoom {
    static let focus = 16.0
    static let destination = 14.0
    static let fitMax = 16.0
    static let clusterMax = 17.0
    static let resetMin = 10.0

    static func mapRect(_ region: MKCoordinateRegion) -> MKMapRect {
        let a = MKMapPoint(CLLocationCoordinate2D(latitude: region.center.latitude + region.span.latitudeDelta / 2,
                                                  longitude: region.center.longitude - region.span.longitudeDelta / 2))
        let b = MKMapPoint(CLLocationCoordinate2D(latitude: region.center.latitude - region.span.latitudeDelta / 2,
                                                  longitude: region.center.longitude + region.span.longitudeDelta / 2))
        return MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    /// Grows or shrinks `rect` around its centre so it is no closer than `maxZoom`
    /// and no further out than `minZoom`.
    static func clamp(_ rect: MKMapRect, maxZoom: Double, minZoom: Double? = nil, in map: MKMapView) -> MKMapRect {
        let center = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        let smallest = mapRect(center: center, zoom: maxZoom, in: map)
        var width = max(rect.width, smallest.width)
        var height = max(rect.height, smallest.height)
        if let minZoom {
            let largest = mapRect(center: center, zoom: minZoom, in: map)
            width = min(width, largest.width)
            height = min(height, largest.height)
        }
        return MKMapRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

    static func mapRect(center: CLLocationCoordinate2D, zoom: Double, in map: MKMapView) -> MKMapRect {
        mapRect(region(center: center, zoom: zoom, in: map))
    }

    static func region(center: CLLocationCoordinate2D, zoom: Double, in map: MKMapView) -> MKCoordinateRegion {
        let width = map.bounds.width > 0 ? map.bounds.width : 393
        let lngDelta = 360 / pow(2, zoom) * Double(width) / 256
        return MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: lngDelta, longitudeDelta: lngDelta))
    }
}

// One-off camera moves the SwiftUI side asks for. A new id makes the same move run again.
struct MapCommand {
    enum Kind {
        case center(CLLocationCoordinate2D)
        case fitCircle(center: CLLocationCoordinate2D, radius: CLLocationDistance)
        case resetToAllPins(fallback: CLLocationCoordinate2D?)
        /// Animated fit to whatever pins are currently on the map (after a filter change).
        case fitPins
    }
    let id = UUID()
    let kind: Kind
}

// The app's map look: roads and suburb/city names (always shown by MapKit), plus only
// the points of interest that help you get around. Everything else (shops, other
// restaurants, etc.) is hidden so our own pins stand out. 3D buildings off.
enum MapLook {
    static let pointsOfInterest = MKPointOfInterestFilter(including: [
        .publicTransport, .parking, .park, .nationalPark,
    ])

    static func standard() -> MKStandardMapConfiguration {
        let config = MKStandardMapConfiguration()
        config.pointOfInterestFilter = pointsOfInterest
        config.elevationStyle = .flat
        return config
    }
}
