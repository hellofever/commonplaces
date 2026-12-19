import Foundation
import Supabase

// Talks to the web app's Places proxy (web/app/api/places/*), signed in with the
// same Supabase session the app already has. Google's key never leaves the server.
enum PlacesClient {
    nonisolated struct SearchResult: Decodable, Identifiable, Hashable {
        let placeId: String
        let name: String
        let address: String
        var id: String { placeId }
    }

    nonisolated struct Details: Decodable {
        let placeId: String
        let name: String
        let address: String
        let lat: Double?
        let lng: Double?
        let phone: String?
        let website: String?
        let priceLevel: Int?
        let openingHours: [OpeningPeriod]?
        let primaryType: String?
        let businessStatus: String?
    }

    enum Failure: LocalizedError {
        case server(Int)
        var errorDescription: String? {
            switch self {
            case .server(401): "Places search needs you to be signed in."
            case .server: "Places search isn't available right now."
            }
        }
    }

    static func search(_ query: String, near bias: Destination?) async throws -> [SearchResult] {
        nonisolated struct Body: Encodable {
            nonisolated struct Bias: Encodable { let lat: Double; let lng: Double }
            let query: String
            let bias: Bias?
        }
        nonisolated struct Response: Decodable { let results: [SearchResult] }
        let biasPoint = bias.flatMap { d in d.lat.flatMap { lat in d.lng.map { Body.Bias(lat: lat, lng: $0) } } }
        let response: Response = try await post("search", Body(query: query, bias: biasPoint))
        return response.results
    }

    static func details(_ placeId: String) async throws -> Details {
        nonisolated struct Body: Encodable { let placeId: String }
        return try await post("details", Body(placeId: placeId))
    }

    private static func post<B: Encodable, R: Decodable>(_ route: String, _ body: B) async throws -> R {
        let session = try await supabase.auth.session
        var request = URLRequest(url: Secrets.webBaseURL.appending(path: "api/places/\(route)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure.server(status) }
        return try JSONDecoder().decode(R.self, from: data)
    }

    // Port of web suggestTagName: Places' primaryType only pre-fills the Type search
    // box; it never picks or creates a Type.
    static func suggestedTypeName(for primaryType: String?) -> String? {
        let map = [
            "bakery": "Bakery", "cafe": "Cafe", "coffee_shop": "Cafe",
            "dessert_shop": "Dessert", "ice_cream_shop": "Dessert",
            "restaurant": "Restaurant", "fine_dining_restaurant": "Restaurant",
        ]
        return primaryType.flatMap { map[$0] }
    }
}
