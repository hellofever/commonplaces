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

    /// The columns both the full list and single-place fetches ask for. Only the
    /// listing's pending update and check time come along; the accepted snapshot is
    /// fetched when a check needs it, so it doesn't double every download.
    private static let restaurantSelect = """
        id, name, lat, lng, address, phone, website, price_level,
        google_place_id, notes, is_favourite, opening_hours,
        primary_tag:tags!restaurants_primary_tag_id_fkey(id, kind, name, color, icon),
        restaurant_tags(tag:tags(id, kind, name, color, icon)),
        listing:restaurant_listings(pending, checked_at)
        """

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
                tagOptions = []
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

    // MARK: Refreshing

    /// What the server has now, as small hashes (supabase/migrations/0015_sync_state.sql).
    nonisolated struct SyncState: Decodable {
        let places: [String: String]
        let tags: String?
        let destinations: String?
        let settings: String?

        func placesVersion(_ destinationId: UUID) -> String {
            // Places embed tag names and colours, so a tag edit also makes them stale.
            "\(places[destinationId.uuidString.lowercased()] ?? "none")/\(tags ?? "")"
        }
    }

    private func fetchSyncState() async -> SyncState? {
        do {
            let state: SyncState = try await supabase.rpc("sync_state").execute().value
            return state
        } catch {
            return nil
        }
    }

    /// Launch and back-to-front both call this; a second call within a few seconds
    /// is dropped.
    private var lastCheckAt: Date?

    /// Asks the server what changed (a few hundred bytes) and downloads only that:
    /// destinations, settings and the active destination's places each come down only
    /// when their hash differs from the saved copy. `force` downloads everything.
    func refresh(force: Bool = false) async {
        if !force, let lastCheckAt, -lastCheckAt.timeIntervalSinceNow < 10 { return }
        lastCheckAt = .now
        let state = await fetchSyncState()
        let settingsVersion = state?.settings ?? "none"

        // No answer (offline, or the function isn't there): fall back to a full refresh.
        let full = force || state == nil || !hasCachedData
        let needDestinations = full || DiskCache.version(of: DiskCache.destinationsFile) != state?.destinations
        let needSettings = full || DiskCache.version(of: DiskCache.settingsFile) != settingsVersion
        let guessedId = activeDestinationId
        let needPlaces = full || guessedId.map { id in
            DiskCache.version(of: DiskCache.restaurantsFile(id)) != state?.placesVersion(id)
        } ?? true

        if !needDestinations && !needSettings && !needPlaces {
            hasLoadedFromNetwork = true
            markSynced()
            LaunchTimer.mark("nothing changed")
            return
        }

        // Start the likely destination's places at the same time as the rest.
        async let destinationsData: Data? = needDestinations ? fetchDestinationsData() : nil
        async let settings: UserSettings?? = needSettings ? fetchUserSettings() : nil
        async let guessedRestaurants: Void = needPlaces
            ? loadRestaurants(forOptional: guessedId, version: guessedId.flatMap { state?.placesVersion($0) })
            : ()
        if needDestinations {
            do {
                if let data = try await destinationsData {
                    destinations = try JSONDecoder().decode([Destination].self, from: data)
                    DiskCache.write(data, to: DiskCache.destinationsFile, version: state?.destinations)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        var fetchedSettings: UserSettings?
        if needSettings, let result = try? await settings {
            fetchedSettings = result
            if let result, let encoded = try? JSONEncoder().encode(result) {
                DiskCache.write(encoded, to: DiskCache.settingsFile, version: settingsVersion)
            } else {
                DiskCache.setVersion(settingsVersion, for: DiskCache.settingsFile)
            }
            clusteringEnabled = result?.clusteringEnabled ?? clusteringEnabled
        } else {
            fetchedSettings = DiskCache.read(UserSettings.self, from: DiskCache.settingsFile)
        }
        _ = await guessedRestaurants
        let picked = pickDestination(settings: fetchedSettings)
        if picked != activeDestinationId || restaurantCache[picked ?? UUID()] == nil {
            activeDestinationId = picked
            restaurants = picked.flatMap { restaurantCache[$0] } ?? []
            if let picked {
                await loadRestaurants(for: picked, version: state?.placesVersion(picked))
            }
        }
        hasLoadedFromNetwork = true
        markSynced()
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
        tagOptions = DiskCache.read([Tag].self, from: DiskCache.tagsFile(id)) ?? []
        UserDefaults.standard.set(id.uuidString, forKey: lastDestinationKey)
        if let userId = session?.user.id {
            _ = try? await supabase
                .from("user_settings")
                .upsert(LastDestinationUpdate(userId: userId, lastDestinationId: id), onConflict: "user_id")
                .execute()
        }
        // Only download the places if the saved copy is behind.
        let state = await fetchSyncState()
        if let state, !restaurants.isEmpty,
           DiskCache.version(of: DiskCache.restaurantsFile(id)) == state.placesVersion(id) {
            return
        }
        await loadRestaurants(for: id, version: state?.placesVersion(id))
    }

    /// Downloads the active destination's places, whatever the saved copy says.
    func loadRestaurants() async {
        guard let destinationId = activeDestinationId else { return }
        await loadRestaurants(for: destinationId, version: nil)
    }

    private func loadRestaurants(forOptional destinationId: UUID?, version: String?) async {
        if let destinationId { await loadRestaurants(for: destinationId, version: version) }
    }

    private func loadRestaurants(for destinationId: UUID, version: String?) async {
        let showSpinner = restaurantCache[destinationId] == nil && activeDestinationId == destinationId && restaurants.isEmpty
        if showSpinner { isLoading = true }
        defer { if showSpinner { isLoading = false } }
        do {
            let data = try await supabase
                .from("restaurants")
                .select(Self.restaurantSelect)
                .eq("destination_id", value: destinationId.uuidString)
                .order("name")
                .execute()
                .data
            let rows = try JSONDecoder().decode([Restaurant].self, from: data)
            DiskCache.write(data, to: DiskCache.restaurantsFile(destinationId), version: version)
            restaurantCache[destinationId] = rows
            // A slow response for a destination we've already left must not overwrite the screen.
            if activeDestinationId == destinationId {
                restaurants = rows
            }
            errorMessage = nil
            markSynced()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Fetches one place and puts it in the list, the memory cache and the saved copy,
    /// instead of downloading the whole destination after an add or edit.
    private func reloadRestaurant(_ id: UUID) async {
        guard let destinationId = activeDestinationId else { return }
        do {
            let data = try await supabase
                .from("restaurants")
                .select(Self.restaurantSelect)
                .eq("id", value: id.uuidString)
                .single()
                .execute()
                .data
            let row = try JSONDecoder().decode(Restaurant.self, from: data)
            DiskCache.upsertRow(data, in: DiskCache.restaurantsFile(destinationId))
            var rows = restaurantCache[destinationId] ?? restaurants
            rows.removeAll { $0.id == id }
            rows.append(row)
            rows.sort { $0.name.localizedCompare($1.name) == .orderedAscending }
            restaurantCache[destinationId] = rows
            if activeDestinationId == destinationId { restaurants = rows }
        } catch {
            // Fall back to the whole list so the screen isn't left out of date.
            await loadRestaurants()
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
        if let i = restaurants.firstIndex(where: { $0.id == id }) {
            change(&restaurants[i])
        }
        for (destinationId, rows) in restaurantCache {
            if let i = rows.firstIndex(where: { $0.id == id }) {
                change(&restaurantCache[destinationId]![i])
                // Keep the saved copy in step so a relaunch shows the change at once.
                let updated = restaurantCache[destinationId]![i]
                DiskCache.patchRow(id: id, in: DiskCache.restaurantsFile(destinationId)) {
                    $0["is_favourite"] = updated.isFavourite
                }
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

    /// Shows the saved list straight away and downloads it again only when the
    /// server's tags have changed since it was saved.
    func loadTagOptions() async {
        guard let destinationId = activeDestinationId else { return }
        let file = DiskCache.tagsFile(destinationId)
        if tagOptions.isEmpty, let saved = DiskCache.read([Tag].self, from: file) {
            tagOptions = saved
        }
        let state = await fetchSyncState()
        if let state, !tagOptions.isEmpty, DiskCache.version(of: file) == state.tags {
            return
        }
        do {
            let data = try await supabase
                .from("tags")
                .select("id, kind, name, color, icon")
                .or("destination_id.is.null,destination_id.eq.\(destinationId.uuidString)")
                .order("name")
                .execute()
                .data
            let rows = try JSONDecoder().decode([Tag].self, from: data)
            if activeDestinationId == destinationId { tagOptions = rows }
            DiskCache.write(data, to: file, version: state?.tags)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Creates a Type, Tag or Area inline (web TagPicker "create"). New Types get the
    /// next colour in the 14-hue palette (web lib/colorTokens.ts) and no icon.
    func createTag(kind: TagKind, name: String) async throws -> Tag {
        let hues = TypeColor.hueOrder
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
        // The saved list is now behind; the next load downloads it again.
        if let destinationId = activeDestinationId {
            DiskCache.setVersion(nil, for: DiskCache.tagsFile(destinationId))
        }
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

    /// Inserts the restaurant, sets its tags in one transaction (RPC), then fetches just
    /// that place so the new pin appears. Returns the new id.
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
        await reloadRestaurant(row.id)
        return row.id
    }

    // MARK: Last sync

    private static let lastSyncedKey = "lastSyncedAt"
    /// When the app last confirmed it matches Supabase, by downloading or by a check
    /// that found nothing new (kept across launches).
    private(set) var lastSyncedAt: Date? = UserDefaults.standard.object(forKey: AppStore.lastSyncedKey) as? Date

    private func markSynced() {
        lastSyncedAt = .now
        UserDefaults.standard.set(lastSyncedAt, forKey: Self.lastSyncedKey)
    }

    // MARK: Google listing changes (0014; see Listing.swift)

    /// A newer Google listing waiting to be reviewed, if any.
    func pendingListing(for id: UUID) -> ListingSnapshot? {
        restaurants.first { $0.id == id }?.listing?.pending
    }

    /// Checks the place's Google listing if it hasn't been checked in 30 days.
    func checkListingIfDue(_ r: Restaurant) async {
        guard r.googlePlaceId != nil else { return }
        if let checked = r.listing?.checkedAt, -checked.timeIntervalSinceNow < ListingState.recheckAfter { return }
        _ = try? await checkListing(r)
    }

    private func fetchListingSnapshot(_ id: UUID) async -> ListingSnapshot? {
        let rows: [ListingSnapshotRow] = (try? await supabase
            .from("restaurant_listings")
            .select("snapshot")
            .eq("restaurant_id", value: id.uuidString)
            .limit(1)
            .execute()
            .value) ?? []
        return rows.first?.snapshot
    }

    /// Fetches the listing and records whether it changed since it was last accepted
    /// (or, with no accepted listing yet, from the place's own fields). Returns the
    /// changed fields.
    @discardableResult
    func checkListing(_ r: Restaurant) async throws -> [ListingField] {
        guard let placeId = r.googlePlaceId else { return [] }
        async let details = PlacesClient.details(placeId)
        async let saved = fetchListingSnapshot(r.id)
        let next = ListingSnapshot(try await details)
        let baseline = await saved
        let changed = next.changes(from: baseline ?? ListingSnapshot(r))
        // First check with nothing to review: it becomes the baseline.
        let newBaseline = baseline == nil && changed.isEmpty
        let pending = changed.isEmpty ? nil : next
        let payload = ListingUpsert(restaurantId: r.id, snapshot: next, includeSnapshot: newBaseline,
                                    pending: pending, checkedAt: .now)
        try await supabase.from("restaurant_listings").upsert(payload, onConflict: "restaurant_id").execute()
        setListing(r.id, ListingState(pending: pending, checkedAt: .now))
        return changed
    }

    /// Settings → "Check all listings": every Google-linked place in this destination,
    /// one at a time. Returns how many were checked and how many changed.
    func checkAllListings(progress: (Int, Int) -> Void) async -> (checked: Int, changed: Int) {
        let linked = restaurants.filter { $0.googlePlaceId != nil }
        var checked = 0, changed = 0
        for r in linked {
            progress(checked, linked.count)
            if let fields = try? await checkListing(r) {
                checked += 1
                if !fields.isEmpty { changed += 1 }
            }
        }
        return (checked, changed)
    }

    /// The person reviewed this listing in the edit form (or added the place from it):
    /// it becomes the baseline. Failures are ignored.
    func acknowledgeListing(_ id: UUID, _ listing: ListingSnapshot) async {
        let payload = ListingUpsert(restaurantId: id, snapshot: listing, includeSnapshot: true,
                                    pending: nil, checkedAt: .now)
        guard (try? await supabase.from("restaurant_listings").upsert(payload, onConflict: "restaurant_id").execute()) != nil
        else { return }
        setListing(id, ListingState(pending: nil, checkedAt: .now))
    }

    private func setListing(_ id: UUID, _ state: ListingState) {
        if let i = restaurants.firstIndex(where: { $0.id == id }) {
            restaurants[i].listing = state
        }
        for (destinationId, rows) in restaurantCache {
            if let i = rows.firstIndex(where: { $0.id == id }) {
                restaurantCache[destinationId]![i].listing = state
            }
        }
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
        await reloadRestaurant(id)
    }

    /// Deletes a place. Its photo rows go with it (cascade); the image files are
    /// removed from storage too.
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
            DiskCache.removeRow(id: id, in: DiskCache.restaurantsFile(destinationId))
        }
    }
}

nonisolated private struct ListingSnapshotRow: Decodable { let snapshot: ListingSnapshot? }
