import MapKit
import SwiftUI

// Apple doesn't allow apps to download map tiles for offline use, so instead we save
// a picture of each destination's opening view. At launch it covers the map until
// MapKit has drawn its real tiles, so the screen is never blank.
enum MapSnapshot {
    private static func name(_ destinationId: UUID, dark: Bool) -> String {
        "snapshot-v4-\(destinationId.uuidString)-\(dark ? "dark" : "light").png"
    }

    static func image(for destinationId: UUID, dark: Bool) -> UIImage? {
        UIImage(contentsOfFile: DiskCache.url(name(destinationId, dark: dark)).path())
    }

    /// Makes the picture once per destination and appearance (on first open).
    static func makeIfMissing(for destination: Destination, size: CGSize, dark: Bool, region: MKCoordinateRegion) {
        let file = DiskCache.url(name(destination.id, dark: dark))
        guard size.width > 0, !FileManager.default.fileExists(atPath: file.path()) else { return }
        let options = MKMapSnapshotter.Options()
        options.region = region
        options.size = size
        options.traitCollection = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        options.preferredConfiguration = MapLook.standard()
        MKMapSnapshotter(options: options).start { snapshot, _ in
            guard let data = snapshot?.image.pngData() else { return }
            try? data.write(to: file, options: .atomic)
        }
    }
}
