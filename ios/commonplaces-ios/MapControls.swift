import CoreLocation
import SwiftUI

enum LocateMode { case free, centred, nearby }

// Bottom-right: Reset and Locate joined in one glass capsule, Apple Maps style.
struct MapControlStack: View {
    let locateMode: LocateMode
    let isLocating: Bool
    let locateDisabled: Bool
    let onReset: () -> Void
    let onLocate: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onReset) {
                Image(systemName: "scope")
                    .frame(width: 48, height: 48)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Show all places")
            Divider().frame(width: 28)
            Button(action: onLocate) {
                Image(systemName: locateIcon)
                    .foregroundStyle(locateMode == .free ? Color.primary : Color(uiColor: TypeColor.logoRed))
                    .symbolEffect(.pulse, isActive: isLocating && !reduceMotion)
                    .frame(width: 48, height: 48)
                    .contentShape(.rect)
            }
            .disabled(locateDisabled)
            .accessibilityLabel("Locate me")
            .accessibilityValue(locateMode == .free ? "Off" : locateMode == .centred ? "Centred on you" : "Showing places near you")
        }
        .font(.system(size: 19, weight: .semibold))
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private var locateIcon: String {
        switch locateMode {
        case .free: "location"
        case .centred: "location.fill"
        case .nearby: "location.circle.fill"
        }
    }
}

struct MapMessagePill: View {
    let text: String

    var body: some View {
        Label {
            Text(text).font(.footnote.weight(.medium))
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect()
    }
}

enum Geo {
    static let destinationRadius: CLLocationDistance = 50_000
    static let fallbackCenter = CLLocationCoordinate2D(latitude: -33.8688, longitude: 151.2093)

    static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    /// Distance from `point` to its n-th nearest place (or the farthest, if fewer).
    static func radiusToNearest(_ n: Int, from point: CLLocationCoordinate2D, in restaurants: [Restaurant]) -> CLLocationDistance? {
        let distances = restaurants.compactMap { r -> CLLocationDistance? in
            guard let lat = r.lat, let lng = r.lng else { return nil }
            return distance(point, CLLocationCoordinate2D(latitude: lat, longitude: lng))
        }.sorted()
        guard !distances.isEmpty else { return nil }
        return distances[min(n, distances.count) - 1]
    }
}

extension Restaurant {
    var coordinate: CLLocationCoordinate2D? {
        guard let lat, let lng else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }
}

extension Destination {
    var coordinate: CLLocationCoordinate2D? {
        guard let lat, let lng else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }
}
