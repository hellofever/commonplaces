import Foundation

// Port of web lib/googleMaps.ts: opens the place's listing, not directions.
// The Google Maps app claims these universal links if installed; otherwise Safari.
enum GoogleMapsURL {
    static func forPlace(_ r: Restaurant) -> URL? {
        let name = r.name.trimmingCharacters(in: .whitespaces)
        let address = r.address?.trimmingCharacters(in: .whitespaces) ?? ""
        let placeId = r.googlePlaceId?.trimmingCharacters(in: .whitespaces) ?? ""

        let query: String
        if !address.isEmpty {
            query = name.isEmpty ? address : "\(name), \(address)"
        } else if let lat = r.lat, let lng = r.lng {
            query = "\(lat),\(lng)"
        } else if !placeId.isEmpty, !name.isEmpty {
            query = name
        } else {
            return nil
        }

        var components = URLComponents(string: "https://www.google.com/maps/search/")!
        components.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: query)]
        if !placeId.isEmpty {
            components.queryItems?.append(URLQueryItem(name: "query_place_id", value: placeId))
        }
        return components.url
    }
}
