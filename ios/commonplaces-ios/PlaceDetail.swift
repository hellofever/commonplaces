import SwiftUI

// What the place card reveals as it's dragged up into a full sheet
// (web RestaurantDetailView): photos, price, contact, weekly hours, notes.
struct PlaceDetail: View {
    @Environment(AppStore.self) private var store
    let restaurant: Restaurant
    var onEdit: () -> Void = {}
    @State private var photoURLs: [URL] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !photoURLs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(photoURLs, id: \.self) { url in
                            AsyncImage(url: url) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Rectangle().fill(.quaternary)
                            }
                            .frame(width: 220, height: 160)
                            .clipShape(.rect(cornerRadius: 14))
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .padding(.horizontal, -24)
            }

            VStack(spacing: 0) {
                if let price = restaurant.priceLevel, price > 0 {
                    row("Price", systemImage: "dollarsign.circle") { Text(String(repeating: "$", count: price)) }
                }
                if let phone = restaurant.phone, !phone.isEmpty,
                   let url = URL(string: "tel:\(phone.filter { "+0123456789".contains($0) })") {
                    row("Phone", systemImage: "phone") { Link(phone, destination: url) }
                }
                if let website = restaurant.website?.trimmingCharacters(in: .whitespaces), !website.isEmpty {
                    row("Website", systemImage: "globe") {
                        // Website is free text; only link out to real http(s) URLs (same as web).
                        if website.lowercased().hasPrefix("http"), let url = URL(string: website) {
                            Link(url.host() ?? website, destination: url)
                        } else {
                            Text(website)
                        }
                    }
                }
                if let address = restaurant.address, !address.isEmpty {
                    row("Address", systemImage: "mappin") { Text(address).multilineTextAlignment(.trailing) }
                }
            }

            if let periods = restaurant.openingHours, !periods.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Hours").font(.headline)
                    ForEach(OpeningHours.weekLines(periods), id: \.day) { line in
                        HStack {
                            Text(line.day).foregroundStyle(.secondary)
                            Spacer()
                            Text(line.hours)
                        }
                        .font(.subheadline)
                    }
                }
            }

            if let notes = restaurant.notes, !notes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Notes").font(.headline)
                    Text(notes).italic().foregroundStyle(.secondary)
                }
            }

            SecondaryButton("Edit place", systemImage: "pencil", action: onEdit)
                .padding(.top, 8)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: restaurant.id) {
            photoURLs = await store.photoURLs(for: restaurant.id)
        }
    }

    private func row<Content: View>(_ title: String, systemImage: String, @ViewBuilder value: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: systemImage).foregroundStyle(.secondary)
                Spacer(minLength: 16)
                value()
            }
            .font(.subheadline)
            .padding(.vertical, 12)
            Divider()
        }
    }
}

extension OpeningHours {
    struct WeekLine { let day: String; let hours: String }

    /// Mon–Sun lines like "9am – 5pm, 6pm – 10pm" or "Closed".
    static func weekLines(_ periods: [OpeningPeriod]) -> [WeekLine] {
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        if periods.contains(where: { $0.close == nil }) {
            return [1, 2, 3, 4, 5, 6, 0].map { WeekLine(day: names[$0], hours: "Open 24 hours") }
        }
        return [1, 2, 3, 4, 5, 6, 0].map { day in
            let spans = periods
                .filter { $0.open.day == day }
                .sorted { ($0.open.hour, $0.open.minute) < ($1.open.hour, $1.open.minute) }
                .compactMap { p -> String? in
                    guard let close = p.close else { return nil }
                    return "\(clock(p.open.hour, p.open.minute)) – \(clock(close.hour, close.minute))"
                }
            return WeekLine(day: names[day], hours: spans.isEmpty ? "Closed" : spans.joined(separator: ", "))
        }
    }
}
