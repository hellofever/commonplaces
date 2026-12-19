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
        // MapKit draws the Apple Maps logo and "Legal" link inside the map's layout
        // margins. They must stay visible: they sit at the very bottom, and the
        // map's buttons are raised (MapScreen.controlsBottomPadding) to clear them.
        map.insetsLayoutMarginsFromSafeArea = true
        map.layoutMargins = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 20)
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
            case .fitBoth(let a, let b):
                var rect = MKMapRect(origin: MKMapPoint(a), size: .init())
                    .union(MKMapRect(origin: MKMapPoint(b), size: .init()))
                rect = MapZoom.clamp(rect, maxZoom: MapZoom.focus, in: map)
                // Clear the top bar and the card (cardHeight, even before bottomInset updates).
                let card = max(bottom, parent?.cardHeight ?? 0)
                let top = map.safeAreaInsets.top + 80
                map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: top, left: 48, bottom: card + 48, right: 48), animated: true)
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
        // Already closer than 16: keep the zoom and only recentre.
        private func focus(on annotation: RestaurantAnnotation, map: MKMapView) {
            let zoom = max(MapZoom.focus, Self.zoom(of: map))
            let rect = MapZoom.mapRect(center: annotation.coordinate, zoom: zoom, in: map)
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
            guard let pin = annotation as? RestaurantAnnotation else { return }
            // MapKit's own (delayed) tap can land where an opened stack's row used to be
            // and deselect the pin we just selected; put it back.
            if let keep = keepSelected, keep.0 == pin.id, keep.1 > .now {
                mapView.selectAnnotation(pin, animated: false)
                return
            }
            // Selecting another pin deselects the old one first; only report a real clear.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                updateLabels(on: mapView)
                guard mapView.selectedAnnotations.isEmpty else { return }
                appliedSelection = nil
                parent?.onSelect(nil)
            }
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            let dragging = mapView.subviews.first?.gestureRecognizers?.contains {
                $0.state == .began || $0.state == .changed
            } ?? false
            if dragging {
                parent?.onUserMove()
                collapseFan(on: mapView, relayout: false)
            }
        }
        private var annotationsByID: [UUID: RestaurantAnnotation] = [:]
        private var centeredDestinationID: UUID?
        private var needsFitToPins = false
        private var clusteringEnabled = true

        // MapKit only re-clusters when annotations are re-added, so a toggle re-adds them all.
        func setClustering(_ enabled: Bool, on map: MKMapView) {
            guard enabled != clusteringEnabled else { return }
            clusteringEnabled = enabled
            applyClusteringForZoom(on: map, force: true)
        }

        // Clusters below the label zoom; from there on, close pins stack instead.
        private var clusteringActive = true

        private func applyClusteringForZoom(on map: MKMapView, force: Bool = false) {
            let active = clusteringEnabled && Self.zoom(of: map) < Self.labelMinZoom
            guard active != clusteringActive || force else { return }
            clusteringActive = active
            // MapKit only re-clusters annotations when they're re-added.
            let all = Array(annotationsByID.values)
            map.removeAnnotations(all)
            map.addAnnotations(all)
        }

        static func zoom(of map: MKMapView) -> Double {
            let lngDelta = max(map.region.span.longitudeDelta, 1e-9)
            return log2(360 * Double(max(map.bounds.width, 1)) / 256 / lngDelta)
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
            if !added.isEmpty || !removed.isEmpty {
                DispatchQueue.main.async { [weak self] in self?.updateLabels(on: map) }
            }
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
            view.clusteringIdentifier = clusteringActive ? "restaurant" : nil
            (view as? RestaurantPinView)?.onTap = { [weak self, weak mapView] in
                guard let self, let mapView, let pin = view.annotation as? RestaurantAnnotation else { return }
                self.handlePinTap(pin, on: mapView)
            }
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            if let pin = annotation as? RestaurantAnnotation {
                // MapKit's own (delayed) selection of a pin whose tap just fanned a stack.
                if let until = suppressSelection[pin.id], until > .now {
                    mapView.deselectAnnotation(pin, animated: false)
                    return
                }
                // Picking a row of an opened stack keeps the list open.
                if !(fannedStack?.contains(pin.id) ?? false) { collapseFan(on: mapView) }
                if pin.id != appliedSelection {
                    appliedSelection = pin.id
                    focus(on: pin, map: mapView)
                    parent?.onSelect(pin.id)
                }
                updateLabels(on: mapView)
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
            // Pins often arrive after the region settles (re-clustering, cluster
            // spread), so lay the names out again once they're in place.
            scheduleLabelRefresh(on: mapView)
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
            applyClusteringForZoom(on: mapView)
            updateLabels(on: mapView)
            // A stack tap zoomed in; if its pins still overlap, list them.
            if let top = pendingFan {
                pendingFan = nil
                if let stack = stacks[top] { fan(stack, on: mapView) }
            }
            // Members can appear a moment after the zoom settles, so give them a beat.
            guard pendingSpread != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.pendingSpread = nil
            }
        }

        // MARK: Name labels and stacks

        private var labelRefresh: DispatchWorkItem?

        /// Coalesces bursts of added pins into one layout, after the spread finishes.
        private func scheduleLabelRefresh(on map: MKMapView) {
            labelRefresh?.cancel()
            let work = DispatchWorkItem { [weak self, weak map] in
                guard let self, let map else { return }
                updateLabels(on: map)
            }
            labelRefresh = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.spreadDuration + 0.05, execute: work)
        }

        /// From this zoom in: names beside pins, and close pins stack instead of clustering.
        static let labelMinZoom = 15.0
        /// Pins whose centres are closer than this (points) form a stack.
        static let stackDistance: CGFloat = 26
        static let stackStep: CGFloat = 6
        /// Row height of an opened stack: each pin+name row is a 48pt hit area, touching.
        static let fanRow: CGFloat = 48
        /// Zoom levels a stack tap zooms in by, capped at maxStackZoom.
        static let stackZoomStep = 2.0
        static let maxStackZoom = 19.0

        /// Each stacked pin's id → its stack, best-ranked (top) first.
        private var stacks: [UUID: [UUID]] = [:]
        private var fannedStack: [UUID]?
        private var pendingFan: UUID?
        private var keepSelected: (UUID, Date)?
        private var suppressSelection: [UUID: Date] = [:]

        private func rank(_ items: [(RestaurantAnnotation, RestaurantPinView)], on map: MKMapView) -> [(RestaurantAnnotation, RestaurantPinView)] {
            let center = CGPoint(x: map.bounds.midX, y: map.bounds.midY)
            let selected = appliedSelection
            return items.sorted { lhs, rhs in
                let (a, b) = (lhs.0, rhs.0)
                if (a.id == selected) != (b.id == selected) { return a.id == selected }
                if a.isFavourite != b.isFavourite { return a.isFavourite }
                if a.isOpenNow != b.isOpenNow { return a.isOpenNow }
                let pa = map.convert(a.coordinate, toPointTo: map), pb = map.convert(b.coordinate, toPointTo: map)
                return hypot(pa.x - center.x, pa.y - center.y) < hypot(pb.x - center.x, pb.y - center.y)
            }
        }

        // Groups overlapping pins into stacks (zoom 15+), then places names greedily:
        // favourites first, then open-now, then nearest the centre. A name shows only
        // if it overlaps no other name, pin or cluster.
        func updateLabels(on map: MKMapView) {
            let visible = annotationsByID.values.compactMap { a -> (RestaurantAnnotation, RestaurantPinView)? in
                guard let v = map.view(for: a) as? RestaurantPinView, v.superview != nil, !v.isHidden else { return nil }
                return (a, v)
            }
            let ranked = rank(visible, on: map)
            let zoomedIn = Self.zoom(of: map) >= Self.labelMinZoom

            // 1. Stacks.
            stacks = [:]
            var groups: [[(RestaurantAnnotation, RestaurantPinView)]] = []
            if zoomedIn {
                var assigned = Set<UUID>()
                for anchor in ranked where !assigned.contains(anchor.0.id) {
                    let p = map.convert(anchor.0.coordinate, toPointTo: map)
                    let group = ranked.filter { item in
                        guard !assigned.contains(item.0.id) else { return false }
                        let q = map.convert(item.0.coordinate, toPointTo: map)
                        return hypot(p.x - q.x, p.y - q.y) < Self.stackDistance
                    }
                    group.forEach { assigned.insert($0.0.id) }
                    groups.append(group)
                }
            } else {
                groups = ranked.map { [$0] }
            }
            for group in groups {
                let ids = group.map(\.0.id)
                let top = group[0]
                let topPoint = map.convert(top.0.coordinate, toPointTo: map)
                for (index, item) in group.enumerated() {
                    if group.count > 1 { stacks[item.0.id] = ids }
                    // Draw every member around the top pin's spot, each a step behind.
                    let point = map.convert(item.0.coordinate, toPointTo: map)
                    let step = CGFloat(index) * Self.stackStep
                    let offset = group.count > 1
                        ? CGPoint(x: topPoint.x - point.x + step, y: topPoint.y - point.y - step)
                        : .zero
                    item.1.centerOffset = offset
                    item.1.zPriority = MKAnnotationViewZPriority(rawValue: 400 - Float(index))
                    item.1.labelSuffix = index == 0 && group.count > 1 ? " +\(group.count - 1)" : ""
                }
            }

            // 2. Names (stack tops only).
            guard zoomedIn else {
                visible.forEach { $0.1.setLabelVisible(false) }
                return
            }
            var obstacles: [CGRect] = map.annotations.compactMap { a in
                guard let v = map.view(for: a), v.superview != nil, !v.isHidden else { return nil }
                return v.frame.insetBy(dx: 2, dy: 2)
            }
            for group in groups {
                group.dropFirst().forEach { $0.1.setLabelVisible(false) }
                let view = group[0].1
                let frame = view.frame
                view.inList = false
                // Selected: name always shows, under the pin.
                if view.isSelected {
                    view.setLabelVisible(true)
                    obstacles.append(view.currentLabelFrame.offsetBy(dx: frame.minX, dy: frame.minY).insetBy(dx: -2, dy: -1))
                    continue
                }
                // Right of the pin first, then left (right-aligned).
                func fits(onLeft: Bool) -> CGRect? {
                    let local = view.labelFrame(onLeft: onLeft)
                    let rect = local.offsetBy(dx: frame.minX, dy: frame.minY)
                    let clear = !obstacles.contains { $0.intersects(rect) && !$0.intersects(frame.insetBy(dx: 4, dy: 4)) }
                    return map.bounds.contains(rect) && clear ? rect : nil
                }
                if let rect = fits(onLeft: false) {
                    view.labelOnLeft = false
                    view.setLabelVisible(true)
                    obstacles.append(rect.insetBy(dx: -2, dy: -1))
                } else if let rect = fits(onLeft: true) {
                    view.labelOnLeft = true
                    view.setLabelVisible(true)
                    obstacles.append(rect.insetBy(dx: -2, dy: -1))
                } else {
                    view.setLabelVisible(false)
                }
            }

            // 3. Keep an opened stack open through programmatic region changes (the
            // zoom that opened it, re-clustering). Only a user drag, a selection or the
            // pins separating closes it.
            if let open = fannedStack {
                if let current = stacks[open[0]], Set(current) == Set(open) {
                    layoutFan(open, on: map)
                } else {
                    fannedStack = nil
                }
            }
        }

        // Tap on a stacked pin zooms in and centres on the stack; if the pins still
        // overlap, they open into a list of 48pt rows with every name. A tap on an
        // opened (or lone) pin selects it as usual.
        func handlePinTap(_ pin: RestaurantAnnotation, on map: MKMapView) {
            if let stack = stacks[pin.id], Set(fannedStack ?? []) != Set(stack) {
                suppressSelection[pin.id] = Date.now.addingTimeInterval(0.6)
                zoom(intoStack: stack, on: map)
                return
            }
            keepSelected = (pin.id, Date.now.addingTimeInterval(0.6))
            map.selectAnnotation(pin, animated: true)
        }

        private func zoom(intoStack stack: [UUID], on map: MKMapView) {
            collapseFan(on: map, relayout: false)
            let members = stack.compactMap { annotationsByID[$0] }
            guard let top = members.first else { return }
            let lat = members.map(\.coordinate.latitude).reduce(0, +) / Double(members.count)
            let lng = members.map(\.coordinate.longitude).reduce(0, +) / Double(members.count)
            let center = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            let current = Self.zoom(of: map)
            let step = max(0, min(Self.maxStackZoom, current + Self.stackZoomStep) - current)
            let camera = MKMapCamera(
                lookingAtCenter: center,
                fromDistance: map.camera.centerCoordinateDistance / pow(2, step),
                pitch: 0,
                heading: 0
            )
            pendingFan = top.id
            let duration = UIAccessibility.isReduceMotionEnabled ? 0 : Self.clusterZoomDuration
            UIView.animate(withDuration: duration, delay: 0, options: .curveEaseInOut) {
                map.camera = camera
            } completion: { _ in
                // Already at max zoom and centred: no region change will fire.
                guard self.pendingFan == top.id else { return }
                self.pendingFan = nil
                self.updateLabels(on: map)
                if let stack = self.stacks[top.id] { self.fan(stack, on: map) }
            }
        }

        // Opens a stack into a vertical list centred on the stack: one 48pt row per pin,
        // pins in a column with their names beside them, rows touching.
        private func fan(_ stack: [UUID], on map: MKMapView) {
            collapseFan(on: map, relayout: false)
            fannedStack = stack
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.18, delay: 0, options: .curveEaseOut) {
                self.layoutFan(stack, on: map)
            }
        }

        private func layoutFan(_ stack: [UUID], on map: MKMapView) {
            guard let top = annotationsByID[stack[0]] else { return }
            let center = map.convert(top.coordinate, toPointTo: map)
            let count = CGFloat(stack.count)
            do {
                for (index, id) in stack.enumerated() {
                    guard let a = self.annotationsByID[id], let v = map.view(for: a) as? RestaurantPinView else { continue }
                    let point = map.convert(a.coordinate, toPointTo: map)
                    let y = center.y + (CGFloat(index) - (count - 1) / 2) * Self.fanRow
                    v.centerOffset = CGPoint(x: center.x - point.x, y: y - point.y)
                    v.zPriority = .max
                    v.labelSuffix = ""
                    v.labelOnLeft = false
                    v.inList = true
                    v.setLabelVisible(true)
                }
            }
        }

        func collapseFan(on map: MKMapView, relayout: Bool = true) {
            guard fannedStack != nil else { return }
            fannedStack = nil
            if relayout {
                UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.15) {
                    self.updateLabels(on: map)
                }
            }
        }

        // Zoom until the cluster's members can show as separate pins, centred on the
        // cluster: at least the label zoom (15) so names always show after a cluster
        // tap, at most 17, never zooming out.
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
            // Zoom 15 is the one rule: from there clustering is off and names show.
            let labelRect = MapZoom.mapRect(center: cluster.coordinate, zoom: Self.labelMinZoom + 0.05, in: map)
            width = min(width, labelRect.width)
            height = min(height, labelRect.height)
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
    let isFavourite: Bool
    let isOpenNow: Bool

    init?(_ restaurant: Restaurant) {
        guard let lat = restaurant.lat, let lng = restaurant.lng else { return nil }
        id = restaurant.id
        coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
        title = restaurant.name
        hue = restaurant.primaryTag?.color
        icon = restaurant.primaryTag?.icon
        isFavourite = restaurant.isFavourite
        isOpenNow = OpeningHours.status(restaurant.openingHours).textTone == .green
    }

    func looksSame(as other: RestaurantAnnotation) -> Bool {
        title == other.title && hue == other.hue && icon == other.icon && isFavourite == other.isFavourite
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
        /// You and the selected place, both visible above the card.
        case fitBoth(CLLocationCoordinate2D, CLLocationCoordinate2D)
    }
    let id = UUID()
    let kind: Kind
}

// The app's map look: roads and suburb/city names (always shown by MapKit), plus only
// the points of interest that help you get around. Everything else (shops, other
// restaurants, etc.) is hidden so our own pins stand out. 3D buildings off.
enum MapLook {
    static let pointsOfInterest = MKPointOfInterestFilter(including: [
        .publicTransport, .parking,
    ])

    static func standard() -> MKStandardMapConfiguration {
        let config = MKStandardMapConfiguration()
        config.pointOfInterestFilter = pointsOfInterest
        config.elevationStyle = .flat
        return config
    }
}
