import Foundation
import os

// Keeps the last server responses on disk so the map can draw pins at launch before
// the network answers. Stores the raw JSON Supabase returned, so it decodes with
// exactly the same models as a live response.
enum DiskCache {
    private static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appending(path: "cache", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Refreshes newer than this are skipped at launch / on returning to the app.
    static let freshFor: TimeInterval = 5 * 60

    static func url(_ name: String) -> URL { folder.appending(path: name) }

    static func write(_ data: Data, to name: String) {
        try? data.write(to: url(name), options: .atomic)
        UserDefaults.standard.set(Date.now, forKey: "fetchedAt.\(name)")
    }

    static func read<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func isFresh(_ name: String) -> Bool {
        guard let date = UserDefaults.standard.object(forKey: "fetchedAt.\(name)") as? Date else { return false }
        return -date.timeIntervalSinceNow < freshFor
    }

    /// After a local edit the file is behind the server; make the next launch refetch.
    static func markStale(_ name: String) {
        UserDefaults.standard.removeObject(forKey: "fetchedAt.\(name)")
    }

    static func clearAll() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("fetchedAt.") {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static func restaurantsFile(_ destinationId: UUID) -> String { "restaurants-\(destinationId.uuidString).json" }
    static let destinationsFile = "destinations.json"
    static let settingsFile = "settings.json"
}

// Launch timings in Xcode's console (filter "launch"): how long until the map,
// cached pins and network pins appear.
enum LaunchTimer {
    private static let start = Date.now
    private static let log = Logger(subsystem: "commonplaces", category: "launch")
    private static var marked: Set<String> = []

    static func mark(_ event: String) {
        guard marked.insert(event).inserted else { return }
        let ms = Int(-start.timeIntervalSinceNow * 1000)
        log.info("launch \(event, privacy: .public): \(ms) ms")
        print("⏱ launch \(event): \(ms) ms")
    }
}
