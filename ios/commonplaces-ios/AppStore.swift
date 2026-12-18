import Foundation
import Observation
import Supabase

// The iOS equivalent of the web AppShell: one shared place for session + data,
// handed to every view through the SwiftUI environment.
@MainActor
@Observable
final class AppStore {
    var session: Session?
    var isCheckingSession = true

    var destinations: [Destination] = []
    var activeDestinationId: UUID?
    var restaurants: [Restaurant] = []
    var isLoading = false
    // null in user_settings means "never set", which the web treats as on.
    var clusteringEnabled = true
    var errorMessage: String?

    // Per-destination cache, so switching back is instant while a refresh runs.
    private var restaurantCache: [UUID: [Restaurant]] = [:]
    private let lastDestinationKey = "lastDestinationId"

    var activeDestination: Destination? {
        destinations.first { $0.id == activeDestinationId }
    }

    /// True when the phone already has pins to show, so the map can open before sign-in
    /// and the network have answered.
    var hasCachedData: Bool { !destinations.isEmpty }

    init() {
        LaunchTimer.mark("store init")
        loadFromDisk()
    }

    // Draw from the last saved responses straight away; the network refresh follows.
    private func loadFromDisk() {
        guard let cachedDestinations = DiskCache.read([Destination].self, from: DiskCache.destinationsFile),
              !cachedDestinations.isEmpty else { return }
        destinations = cachedDestinations
        let settings = DiskCache.read(UserSettings.self, from: DiskCache.settingsFile)
        clusteringEnabled = settings?.clusteringEnabled ?? true
        activeDestinationId = pickDestination(settings: settings)
        if let id = activeDestinationId,
           let rows = DiskCache.read([Restaurant].self, from: DiskCache.restaurantsFile(id)) {
            restaurantCache[id] = rows
            restaurants = rows
            LaunchTimer.mark("cached pins ready (\(rows.count))")
        }
    }

    func watchAuth() async {
        for await (event, rawSession) in supabase.auth.authStateChanges {
            // With emitLocalSessionAsInitialSession the stored session arrives even if
            // expired. Keep waiting while supabase refreshes it, rather than flashing
            // the sign-in screen (cached pins stay on screen meanwhile).
            if event == .initialSession, let rawSession, rawSession.isExpired {
                continue
            }
            let session = (rawSession?.isExpired ?? true) ? nil : rawSession
            self.session = session
            isCheckingSession = false
            LaunchTimer.mark("session resolved")
            if session != nil {
                // Token refreshes also arrive here; only (re)load on launch or sign-in.
                if event == .initialSession || event == .signedIn || !hasLoadedFromNetwork {
                    await refresh(force: event == .signedIn)
                }
            } else if event == .signedOut || event == .initialSession {
                destinations = []
                restaurants = []
                restaurantCache = [:]
                activeDestinationId = nil
                hasLoadedFromNetwork = false
                DiskCache.clearAll()
            }
        }
    }

    private var hasLoadedFromNetwork = false

    func signIn(email: String, password: String) async throws {
        try await supabase.auth.signIn(email: email, password: password)
    }

    func signOut() async {
        try? await supabase.auth.signOut()
    }

    /// Fetches destinations, settings and the active destination's places in parallel.
    /// Skipped when the saved copy is only a few minutes old, unless forced.
    func refresh(force: Bool = false) async {
        let restaurantsFresh = activeDestinationId.map { DiskCache.isFresh(DiskCache.restaurantsFile($0)) } ?? false
        if !force && hasCachedData && DiskCache.isFresh(DiskCache.destinationsFile) && restaurantsFresh {
            hasLoadedFromNetwork = true
            return
        }
        // Start the likely destination's places at the same time as the rest.
        let guessedId = activeDestinationId
        async let destinationsData = fetchDestinationsData()
        async let settings = fetchUserSettings()
        async let guessedRestaurants: Void = loadRestaurants(forOptional: guessedId)
        do {
            let data = try await destinationsData
            destinations = try JSONDecoder().decode([Destination].self, from: data)
            DiskCache.write(data, to: DiskCache.destinationsFile)
        } catch {
            errorMessage = error.localizedDescription
        }
        let fetchedSettings = try? await settings
        if let fetchedSettings, let encoded = try? JSONEncoder().encode(fetchedSettings) {
            DiskCache.write(encoded, to: DiskCache.settingsFile)
        }
        clusteringEnabled = fetchedSettings?.clusteringEnabled ?? clusteringEnabled
        _ = await guessedRestaurants
        let picked = pickDestination(settings: fetchedSettings)
        if picked != activeDestinationId || restaurantCache[picked ?? UUID()] == nil {
            activeDestinationId = picked
            restaurants = picked.flatMap { restaurantCache[$0] } ?? []
            await loadRestaurants()
        }
        hasLoadedFromNetwork = true
        LaunchTimer.mark("network pins ready (\(restaurants.count))")
    }

    private func fetchDestinationsData() async throws -> Data {
        try await supabase
            .from("destinations")
            .select("id, name, lat, lng")
            .order("created_at", ascending: true)
            .execute()
            .data
    }

    // Same order as the web: account setting → this device → oldest destination.
    private func pickDestination(settings: UserSettings?) -> UUID? {
        let ids = Set(destinations.map(\.id))
        if let id = settings?.lastDestinationId, ids.contains(id) {
            return id
        }
        if let raw = UserDefaults.standard.string(forKey: lastDestinationKey),
           let id = UUID(uuidString: raw), ids.contains(id) {
            return id
        }
        return destinations.first?.id
    }

    private func fetchUserSettings() async throws -> UserSettings? {
        guard let userId = session?.user.id else { return nil }
        let rows: [UserSettings] = try await supabase
            .from("user_settings")
            .select("user_id, last_destination_id, clustering_enabled")
            .eq("user_id", value: userId.uuidString)
            .limit(1)
            .execute()
            .value
        return rows.first
    }

    func switchDestination(to id: UUID) async {
        guard id != activeDestinationId else { return }
        activeDestinationId = id
        restaurants = restaurantCache[id]
            ?? DiskCache.read([Restaurant].self, from: DiskCache.restaurantsFile(id))
            ?? []
        UserDefaults.standard.set(id.uuidString, forKey: lastDestinationKey)
        if let userId = session?.user.id {
            _ = try? await supabase
                .from("user_settings")
                .upsert(LastDestinationUpdate(userId: userId, lastDestinationId: id), onConflict: "user_id")
                .execute()
        }
        await loadRestaurants()
    }

    func loadRestaurants() async {
        guard let destinationId = activeDestinationId else { return }
        await loadRestaurants(for: destinationId)
    }

    private func loadRestaurants(forOptional destinationId: UUID?) async {
        if let destinationId { await loadRestaurants(for: destinationId) }
    }

    private func loadRestaurants(for destinationId: UUID) async {
        let showSpinner = restaurantCache[destinationId] == nil && activeDestinationId == destinationId && restaurants.isEmpty
        if showSpinner { isLoading = true }
        defer { if showSpinner { isLoading = false } }
        do {
            let data = try await supabase
                .from("restaurants")
                .select("""
                    id, name, lat, lng, address, phone, website, price_level,
                    google_place_id, notes, is_favourite, opening_hours,
                    primary_tag:tags!restaurants_primary_tag_id_fkey(id, kind, name, color, icon),
                    restaurant_tags(tag:tags(id, kind, name, color, icon))
                    """)
                .eq("destination_id", value: destinationId.uuidString)
                .order("name")
                .execute()
                .data
            let rows = try JSONDecoder().decode([Restaurant].self, from: data)
            DiskCache.write(data, to: DiskCache.restaurantsFile(destinationId))
            restaurantCache[destinationId] = rows
            // A slow response for a destination we've already left must not overwrite the screen.
            if activeDestinationId == destinationId {
                restaurants = rows
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // Optimistic, like the web: flip it now, write only that column, undo on failure.
    func setFavourite(_ restaurantId: UUID, _ value: Bool) async {
        updateRestaurant(restaurantId) { $0.isFavourite = value }
        do {
            try await supabase
                .from("restaurants")
                .update(["is_favourite": value])
                .eq("id", value: restaurantId.uuidString)
                .execute()
        } catch {
            updateRestaurant(restaurantId) { $0.isFavourite = !value }
            errorMessage = "Couldn't update favourite."
        }
    }

    private func updateRestaurant(_ id: UUID, _ change: (inout Restaurant) -> Void) {
        if let destinationId = activeDestinationId {
            DiskCache.markStale(DiskCache.restaurantsFile(destinationId))
        }
        if let i = restaurants.firstIndex(where: { $0.id == id }) {
            change(&restaurants[i])
        }
        for (destinationId, rows) in restaurantCache {
            if let i = rows.firstIndex(where: { $0.id == id }) {
                change(&restaurantCache[destinationId]![i])
            }
        }
    }

    // Shared with the web through user_settings (same row as last destination).
    func setClustering(_ enabled: Bool) async {
        let previous = clusteringEnabled
        clusteringEnabled = enabled
        guard let userId = session?.user.id else { return }
        do {
            try await supabase
                .from("user_settings")
                .upsert(ClusteringUpdate(userId: userId, clusteringEnabled: enabled), onConflict: "user_id")
                .execute()
        } catch {
            clusteringEnabled = previous
            errorMessage = "Couldn't save the clustering setting."
        }
    }

    // Signed URLs for a place's photos (private bucket), cached for the session so
    // reopening a place doesn't re-sign or re-download.
    private var photoURLCache: [UUID: [URL]] = [:]

    func photoURLs(for restaurantId: UUID) async -> [URL] {
        if let cached = photoURLCache[restaurantId] { return cached }
        do {
            let rows: [PhotoRow] = try await supabase
                .from("restaurant_photos")
                .select("storage_path")
                .eq("restaurant_id", value: restaurantId.uuidString)
                .order("created_at", ascending: true)
                .execute()
                .value
            guard !rows.isEmpty else { photoURLCache[restaurantId] = []; return [] }
            let results = try await supabase.storage
                .from("restaurant-photos")
                .createSignedURLs(paths: rows.map(\.storagePath), expiresIn: 60 * 60)
            // A photo that fails to sign is skipped rather than failing the whole gallery.
            let urls = results.compactMap { result -> URL? in
                if case .success(_, let url) = result { return url }
                return nil
            }
            photoURLCache[restaurantId] = urls
            return urls
        } catch {
            return []
        }
    }

    // MARK: Adding places

    /// Every Type (global) plus this destination's Tags and Areas, for the add form.
    var tagOptions: [Tag] = []

    func loadTagOptions() async {
        guard let destinationId = activeDestinationId else { return }
        do {
            tagOptions = try await supabase
                .from("tags")
                .select("id, kind, name, color, icon")
                .or("destination_id.is.null,destination_id.eq.\(destinationId.uuidString)")
                .order("name")
                .execute()
                .value
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Creates a Type, Tag or Area inline (web TagPicker "create"). New Types get the
    /// next colour in the 9-hue palette and no icon.
    func createTag(kind: TagKind, name: String) async throws -> Tag {
        let hues = ["pink", "red", "amber", "yellow", "green", "teal", "cyan", "blue", "purple"]
        let typeCount = tagOptions.filter { $0.kind == .type }.count
        let isType = kind == .type
        let tag: Tag = try await supabase
            .from("tags")
            .insert(NewTag(
                kind: kind.rawValue,
                name: name,
                color: isType ? hues[typeCount % hues.count] : nil,
                icon: nil,
                destinationId: isType ? nil : activeDestinationId
            ))
            .select("id, kind, name, color, icon")
            .single()
            .execute()
            .value
        tagOptions.append(tag)
        return tag
    }

    /// Duplicate check before the form opens (google_place_id is unique).
    func existingRestaurant(placeId: String) async -> Restaurant? {
        if let local = restaurants.first(where: { $0.googlePlaceId == placeId }) { return local }
        let rows: [IDRow] = (try? await supabase
            .from("restaurants")
            .select("id")
            .eq("google_place_id", value: placeId)
            .limit(1)
            .execute()
            .value) ?? []
        guard let id = rows.first?.id else { return nil }
        return restaurantCache.values.flatMap { $0 }.first { $0.id == id }
    }

    /// Inserts the restaurant, sets its tags in one transaction (RPC), then refreshes
    /// the active destination so the new pin appears. Returns the new id.
    func addRestaurant(_ new: NewRestaurant, tagIds: [UUID]) async throws -> UUID {
        let row: IDRow = try await supabase
            .from("restaurants")
            .insert(new)
            .select("id")
            .single()
            .execute()
            .value
        try await supabase
            .rpc("replace_restaurant_tags", params: ReplaceTagsParams(p_restaurant_id: row.id, p_tag_ids: tagIds))
            .execute()
        await loadRestaurants()
        return row.id
    }

    // MARK: Editing places

    /// Updates a saved place (scalar columns + tags), like the web edit form. The
    /// favourite flag isn't touched, so saving can't clobber it.
    func saveRestaurant(_ id: UUID, _ fields: NewRestaurant, tagIds: [UUID]) async throws {
        try await supabase
            .from("restaurants")
            .update(fields)
            .eq("id", value: id.uuidString)
            .execute()
        try await supabase
            .rpc("replace_restaurant_tags", params: ReplaceTagsParams(p_restaurant_id: id, p_tag_ids: tagIds))
            .execute()
        await loadRestaurants()
    }

    /// Deletes a place. Its photo rows go with it (cascade); the image files are
    /// removed from storage too, which the web doesn't do yet.
    func deleteRestaurant(_ id: UUID) async throws {
        let photos: [PhotoRow] = (try? await supabase
            .from("restaurant_photos")
            .select("storage_path")
            .eq("restaurant_id", value: id.uuidString)
            .execute()
            .value) ?? []
        try await supabase
            .from("restaurants")
            .delete()
            .eq("id", value: id.uuidString)
            .execute()
        if !photos.isEmpty {
            _ = try? await supabase.storage
                .from("restaurant-photos")
                .remove(paths: photos.map(\.storagePath))
        }
        photoURLCache[id] = nil
        restaurants.removeAll { $0.id == id }
        if let destinationId = activeDestinationId {
            restaurantCache[destinationId]?.removeAll { $0.id == id }
            DiskCache.markStale(DiskCache.restaurantsFile(destinationId))
        }
    }
}
