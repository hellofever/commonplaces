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

    static func url(_ name: String) -> URL { folder.appending(path: name) }

    /// Writes a response and remembers which server version (a `sync_state` hash) it
    /// matches, so the next check can tell whether it's still current.
    static func write(_ data: Data, to name: String, version: String?) {
        try? data.write(to: url(name), options: .atomic)
        setVersion(version, for: name)
    }

    static func read<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func version(of name: String) -> String? {
        UserDefaults.standard.string(forKey: "version.\(name)")
    }

    static func setVersion(_ version: String?, for name: String) {
        UserDefaults.standard.set(version, forKey: "version.\(name)")
    }

    /// Replaces (or appends) one row in a saved array response, matched by "id", so a
    /// local add or edit survives a relaunch without downloading the whole list. The
    /// saved version is left as it was: the next check still picks up anything else
    /// that changed on the server.
    static func upsertRow(_ row: Data, in name: String) {
        guard let rowObject = try? JSONSerialization.jsonObject(with: row) as? [String: Any],
              let id = rowObject["id"] as? String else { return }
        var rows = (try? Data(contentsOf: url(name)))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        if let i = rows.firstIndex(where: { ($0["id"] as? String)?.lowercased() == id.lowercased() }) {
            rows[i] = rowObject
        } else {
            rows.append(rowObject)
        }
        if let data = try? JSONSerialization.data(withJSONObject: rows) {
            try? data.write(to: url(name), options: .atomic)
        }
    }

    /// Changes fields of one saved row in place (e.g. is_favourite).
    static func patchRow(id: UUID, in name: String, _ change: (inout [String: Any]) -> Void) {
        guard var rows = (try? Data(contentsOf: url(name)))
            .flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] }),
              let i = rows.firstIndex(where: { ($0["id"] as? String)?.lowercased() == id.uuidString.lowercased() })
        else { return }
        change(&rows[i])
        if let data = try? JSONSerialization.data(withJSONObject: rows) {
            try? data.write(to: url(name), options: .atomic)
        }
    }

    static func removeRow(id: UUID, in name: String) {
        guard var rows = (try? Data(contentsOf: url(name)))
            .flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] }) else { return }
        rows.removeAll { ($0["id"] as? String)?.lowercased() == id.uuidString.lowercased() }
        if let data = try? JSONSerialization.data(withJSONObject: rows) {
            try? data.write(to: url(name), options: .atomic)
        }
    }

    static func clearAll() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for key in UserDefaults.standard.dictionaryRepresentation().keys
        where key.hasPrefix("version.") || key.hasPrefix("fetchedAt.") {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static func restaurantsFile(_ destinationId: UUID) -> String { "restaurants-\(destinationId.uuidString).json" }
    static func tagsFile(_ destinationId: UUID) -> String { "tags-\(destinationId.uuidString).json" }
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
