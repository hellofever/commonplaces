import SwiftUI

// Search lives in the same bottom sheet as the place card: it opens full height,
// and picking a result shrinks that sheet down to the result's card.
struct SearchSheet: View {
    let restaurants: [Restaurant]
    @Binding var query: String
    let onPick: (Restaurant) -> Void
    let onClose: () -> Void
    @FocusState private var focused: Bool

    private var results: [Restaurant] {
        query.trimmingCharacters(in: .whitespaces).isEmpty ? [] : restaurants.filter { $0.matches(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search places", text: $query)
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .glassEffect(.regular.interactive(), in: .capsule)

                Button("Close", systemImage: "xmark", role: .close, action: onClose)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 8)

            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Spacer()
            } else if results.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                List(results) { restaurant in
                    Button { onPick(restaurant) } label: {
                        SearchResultRow(restaurant: restaurant)
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .onAppear { focused = true }
    }
}

// The card's summary without its buttons (web: RestaurantCardContent showActions=false).
struct SearchResultRow: View {
    let restaurant: Restaurant

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(restaurant.name).font(.headline)
            let tags = (restaurant.types + restaurant.areas).map(\.name).joined(separator: " · ")
            if !tags.isEmpty {
                Text(tags).font(.caption).foregroundStyle(.secondary)
            }
            if let address = restaurant.address, !address.isEmpty {
                Text(address).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            let status = OpeningHours.status(restaurant.openingHours)
            Text(status.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(status.textTone == .green ? .green : status.textTone == .red ? .red : status.textTone == .amber ? .orange : .secondary)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}
