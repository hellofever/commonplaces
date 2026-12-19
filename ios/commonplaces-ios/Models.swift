import Foundation

// The project makes everything @MainActor by default. Supabase decodes rows off the
// main actor, so the data models opt out with `nonisolated`.

nonisolated struct Destination: Decodable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let lat: Double?
    let lng: Double?
}

nonisolated enum TagKind: String, Decodable {
    case type, tags, area
}

nonisolated struct Tag: Decodable, Identifiable, Hashable {
    let id: UUID
    let kind: TagKind
    let name: String
    let color: String?
    let icon: String?
}

nonisolated struct Restaurant: Decodable, Identifiable {
    let id: UUID
    let name: String
    let lat: Double?
    let lng: Double?
    let address: String?
    let phone: String?
    let website: String?
    let priceLevel: Int?
    let googlePlaceId: String?
    let notes: String?
    var isFavourite: Bool
    let openingHours: [OpeningPeriod]?
    let primaryTag: Tag?
    let allTags: [Tag]
    /// Google listing tracking (restaurant_listings, 0014): a pending update and when
    /// it was last checked. Nil when the place has never been checked.
    var listing: ListingState?

    var types: [Tag] { allTags.filter { $0.kind == .type } }
    var tags: [Tag] { allTags.filter { $0.kind == .tags } }
    var areas: [Tag] { allTags.filter { $0.kind == .area } }
    var hasLocation: Bool { lat != nil && lng != nil }

    nonisolated private struct TagLink: Decodable { let tag: Tag }

    enum CodingKeys: String, CodingKey {
        case id, name, lat, lng, address, phone, website, notes
        case priceLevel = "price_level"
        case googlePlaceId = "google_place_id"
        case isFavourite = "is_favourite"
        case openingHours = "opening_hours"
        case primaryTag = "primary_tag"
        case restaurantTags = "restaurant_tags"
        case listing
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        lat = try c.decodeIfPresent(Double.self, forKey: .lat)
        lng = try c.decodeIfPresent(Double.self, forKey: .lng)
        address = try c.decodeIfPresent(String.self, forKey: .address)
        phone = try c.decodeIfPresent(String.self, forKey: .phone)
        website = try c.decodeIfPresent(String.self, forKey: .website)
        priceLevel = try c.decodeIfPresent(Int.self, forKey: .priceLevel)
        googlePlaceId = try c.decodeIfPresent(String.self, forKey: .googlePlaceId)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        isFavourite = try c.decodeIfPresent(Bool.self, forKey: .isFavourite) ?? false
        primaryTag = try c.decodeIfPresent(Tag.self, forKey: .primaryTag)
        // A malformed hours blob shouldn't hide the whole restaurant.
        openingHours = (try? c.decodeIfPresent([OpeningPeriod].self, forKey: .openingHours)) ?? nil
        // The join comes back as [{ tag: {...} }]; flatten it to [Tag].
        allTags = (try c.decodeIfPresent([TagLink].self, forKey: .restaurantTags) ?? []).map(\.tag)
        // One-to-one embed: PostgREST returns an object (or null). Accept a one-item
        // array too, and never let a bad listing hide the place.
        listing = (try? c.decodeIfPresent(ListingState.self, forKey: .listing))
            ?? (try? c.decodeIfPresent([ListingState].self, forKey: .listing))?.first
    }
}

nonisolated struct UserSettings: Codable {
    let userId: UUID
    var lastDestinationId: UUID?
    var clusteringEnabled: Bool?

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case lastDestinationId = "last_destination_id"
        case clusteringEnabled = "clustering_enabled"
    }
}

nonisolated struct LastDestinationUpdate: Encodable {
    let userId: UUID
    let lastDestinationId: UUID

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case lastDestinationId = "last_destination_id"
    }
}

nonisolated struct ClusteringUpdate: Encodable {
    let userId: UUID
    let clusteringEnabled: Bool

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case clusteringEnabled = "clustering_enabled"
    }
}

nonisolated struct PhotoRow: Decodable {
    let storagePath: String
    enum CodingKeys: String, CodingKey { case storagePath = "storage_path" }
}

// Insert payload for a new restaurant (web RestaurantInput minus the tag ids).
nonisolated struct NewRestaurant: Encodable {
    var name: String
    var destinationId: UUID
    var primaryTagId: UUID?
    var lat: Double?
    var lng: Double?
    var address: String?
    var phone: String?
    var website: String?
    var priceLevel: Int?
    var openingHours: [OpeningPeriodPayload]?
    var googlePlaceId: String?
    var notes: String?

    enum CodingKeys: String, CodingKey {
        case name, lat, lng, address, phone, website, notes
        case destinationId = "destination_id"
        case primaryTagId = "primary_tag_id"
        case priceLevel = "price_level"
        case openingHours = "opening_hours"
        case googlePlaceId = "google_place_id"
    }

    // Encode nil as JSON null so every column is explicit, like the web insert.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(destinationId, forKey: .destinationId)
        try c.encode(primaryTagId, forKey: .primaryTagId)
        try c.encode(lat, forKey: .lat)
        try c.encode(lng, forKey: .lng)
        try c.encode(address, forKey: .address)
        try c.encode(phone, forKey: .phone)
        try c.encode(website, forKey: .website)
        try c.encode(priceLevel, forKey: .priceLevel)
        try c.encode(openingHours, forKey: .openingHours)
        try c.encode(googlePlaceId, forKey: .googlePlaceId)
        try c.encode(notes, forKey: .notes)
    }
}

nonisolated struct OpeningPeriodPayload: Encodable {
    nonisolated struct Point: Encodable { let day: Int; let hour: Int; let minute: Int }
    let open: Point
    let close: Point?

    init(_ p: OpeningPeriod) {
        open = Point(day: p.open.day, hour: p.open.hour, minute: p.open.minute)
        close = p.close.map { Point(day: $0.day, hour: $0.hour, minute: $0.minute) }
    }
}

nonisolated struct NewTag: Encodable {
    let kind: String
    let name: String
    let color: String?
    let icon: String?
    let destinationId: UUID?

    enum CodingKeys: String, CodingKey {
        case kind, name, color, icon
        case destinationId = "destination_id"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(name, forKey: .name)
        try c.encode(color, forKey: .color)
        try c.encode(icon, forKey: .icon)
        try c.encode(destinationId, forKey: .destinationId)
    }
}

nonisolated struct ReplaceTagsParams: Encodable {
    let p_restaurant_id: UUID
    let p_tag_ids: [UUID]
}

nonisolated struct IDRow: Decodable { let id: UUID }
