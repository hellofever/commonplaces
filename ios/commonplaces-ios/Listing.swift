import Foundation

// Google listing change tracking, same rules as web/lib/listing.ts and
// supabase/migrations/0014_listing_updates.sql: changes are measured against the
// listing as last accepted (listing_snapshot), not the place's own fields, so a
// deliberate edit never counts as a listing change.

nonisolated struct ListingSnapshot: Codable, Equatable {
    var name: String
    var address: String?
    var lat: Double?
    var lng: Double?
    var phone: String?
    var website: String?
    var priceLevel: Int?
    var openingHours: [OpeningPeriod]?
    var businessStatus: String?

    enum CodingKeys: String, CodingKey {
        case name, address, lat, lng, phone, website
        case priceLevel = "price_level"
        case openingHours = "opening_hours"
        case businessStatus = "business_status"
    }

    // Explicit nulls, matching what the web writes.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(address, forKey: .address)
        try c.encode(lat, forKey: .lat)
        try c.encode(lng, forKey: .lng)
        try c.encode(phone, forKey: .phone)
        try c.encode(website, forKey: .website)
        try c.encode(priceLevel, forKey: .priceLevel)
        try c.encode(openingHours?.map(OpeningPeriodPayload.init), forKey: .openingHours)
        try c.encode(businessStatus, forKey: .businessStatus)
    }

    init(name: String, address: String?, lat: Double?, lng: Double?, phone: String?, website: String?,
         priceLevel: Int?, openingHours: [OpeningPeriod]?, businessStatus: String?) {
        self.name = name
        self.address = address
        self.lat = lat
        self.lng = lng
        self.phone = phone
        self.website = website
        self.priceLevel = priceLevel
        self.openingHours = openingHours
        self.businessStatus = businessStatus
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        address = try c.decodeIfPresent(String.self, forKey: .address)
        lat = try c.decodeIfPresent(Double.self, forKey: .lat)
        lng = try c.decodeIfPresent(Double.self, forKey: .lng)
        phone = try c.decodeIfPresent(String.self, forKey: .phone)
        website = try c.decodeIfPresent(String.self, forKey: .website)
        priceLevel = try c.decodeIfPresent(Int.self, forKey: .priceLevel)
        openingHours = (try? c.decodeIfPresent([OpeningPeriod].self, forKey: .openingHours)) ?? nil
        businessStatus = try c.decodeIfPresent(String.self, forKey: .businessStatus)
    }

    init(_ d: PlacesClient.Details) {
        self.init(name: d.name, address: d.address.isEmpty ? nil : d.address, lat: d.lat, lng: d.lng,
                  phone: d.phone, website: d.website, priceLevel: d.priceLevel,
                  openingHours: d.openingHours, businessStatus: d.businessStatus)
    }

    /// A place's own fields, for places with no accepted listing yet.
    init(_ r: Restaurant) {
        self.init(name: r.name, address: r.address, lat: r.lat, lng: r.lng, phone: r.phone,
                  website: r.website, priceLevel: r.priceLevel, openingHours: r.openingHours,
                  businessStatus: nil)
    }

    /// Fields where `self` (the newer listing) differs from `base`.
    func changes(from base: ListingSnapshot) -> [ListingField] {
        func norm(_ s: String?) -> String {
            (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        func hoursKey(_ p: [OpeningPeriod]?) -> String {
            (p ?? []).map { period in
                let point = { (x: OpeningPeriod.Point?) in x.map { "\($0.day):\($0.hour):\($0.minute)" } ?? "-" }
                return "\(point(period.open))>\(point(period.close))"
            }.joined(separator: "|")
        }
        var out: [ListingField] = []
        if norm(base.name) != norm(name) { out.append(.name) }
        if norm(base.address) != norm(address) { out.append(.address) }
        if let lat, let lng {
            if let bLat = base.lat, let bLng = base.lng {
                if Self.metres(bLat, bLng, lat, lng) > 25 { out.append(.location) }
            } else {
                out.append(.location)
            }
        }
        if norm(base.phone) != norm(phone) { out.append(.phone) }
        if norm(base.website) != norm(website) { out.append(.website) }
        if base.priceLevel != priceLevel { out.append(.price) }
        if hoursKey(base.openingHours) != hoursKey(openingHours) { out.append(.hours) }
        if let businessStatus, businessStatus != "OPERATIONAL", businessStatus != base.businessStatus {
            out.append(.status)
        }
        return out
    }

    var closedLabel: String? {
        switch businessStatus {
        case "CLOSED_PERMANENTLY": "Permanently closed"
        case "CLOSED_TEMPORARILY": "Temporarily closed"
        default: nil
        }
    }

    private static func metres(_ aLat: Double, _ aLng: Double, _ bLat: Double, _ bLng: Double) -> Double {
        let rad = Double.pi / 180
        let x = (bLng - aLng) * rad * cos((aLat + bLat) / 2 * rad)
        let y = (bLat - aLat) * rad
        return (x * x + y * y).squareRoot() * 6_371_000
    }
}

// Main-actor helpers (PlaceDraft and OpeningHours live on the main actor).
extension ListingSnapshot {
    /// The edit form's current values.
    @MainActor init(_ d: PlaceDraft) {
        func blank(_ s: String) -> String? {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        self.init(name: d.name, address: blank(d.address), lat: d.lat, lng: d.lng, phone: blank(d.phone),
                  website: blank(d.website), priceLevel: d.priceLevel, openingHours: d.openingHours,
                  businessStatus: nil)
    }

    @MainActor func describe(_ field: ListingField) -> String {
        let none = "—"
        switch field {
        case .name: return name.isEmpty ? none : name
        case .address: return address ?? none
        case .location:
            guard let lat, let lng else { return none }
            return String(format: "%.5f, %.5f", lat, lng)
        case .phone: return phone ?? none
        case .website: return website ?? none
        case .price: return priceLevel.map { String(repeating: "$", count: $0) } ?? none
        case .hours:
            guard let openingHours, !openingHours.isEmpty else { return none }
            return OpeningHours.weekLines(openingHours).map { "\($0.day) \($0.hours)" }.joined(separator: "\n")
        case .status: return closedLabel ?? "Open"
        }
    }

}

nonisolated enum ListingField: CaseIterable, Hashable {
    case name, address, location, phone, website, price, hours, status

    var label: String {
        switch self {
        case .name: "Name"
        case .address: "Address"
        case .location: "Map location"
        case .phone: "Phone"
        case .website: "Website"
        case .price: "Price"
        case .hours: "Hours"
        case .status: "Status"
        }
    }
}

/// A place's listing-tracking columns, loaded separately from the places so the app
/// keeps working if the 0014 migration hasn't been applied yet.
nonisolated struct ListingState: Decodable {
    let id: UUID
    var snapshot: ListingSnapshot?
    var update: ListingSnapshot?
    var checkedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case snapshot = "listing_snapshot"
        case update = "listing_update"
        case checkedAt = "listing_checked_at"
    }

    init(id: UUID, snapshot: ListingSnapshot?, update: ListingSnapshot?, checkedAt: Date?) {
        self.id = id
        self.snapshot = snapshot
        self.update = update
        self.checkedAt = checkedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        snapshot = try? c.decodeIfPresent(ListingSnapshot.self, forKey: .snapshot)
        update = try? c.decodeIfPresent(ListingSnapshot.self, forKey: .update)
        checkedAt = (try c.decodeIfPresent(String.self, forKey: .checkedAt)).flatMap(Self.parseDate)
    }

    // Postgres timestamptz, with or without fractional seconds.
    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    static let recheckAfter: TimeInterval = 30 * 24 * 60 * 60
}

/// Write payload for the listing columns (explicit nulls).
nonisolated struct ListingUpdatePayload: Encodable {
    var snapshot: ListingSnapshot?
    var includeSnapshot: Bool
    var update: ListingSnapshot?
    var checkedAt: Date

    enum CodingKeys: String, CodingKey {
        case snapshot = "listing_snapshot"
        case update = "listing_update"
        case checkedAt = "listing_checked_at"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if includeSnapshot { try c.encode(snapshot, forKey: .snapshot) }
        try c.encode(update, forKey: .update)
        try c.encode(ISO8601DateFormatter().string(from: checkedAt), forKey: .checkedAt)
    }
}
