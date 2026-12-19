import SwiftUI

// Edit form: "Update from listing". Fetches the place's current Google listing (or
// starts from a change the background check already found), lists each field that
// differs from the form as old → new with a tick, and applies the ticked ones to the
// form. Saving then records the listing as reviewed (see AppStore.acknowledgeListing).
struct ListingUpdateSection: View {
    let placeId: String
    let pending: ListingSnapshot?
    @Binding var draft: PlaceDraft
    @Binding var reviewed: ListingSnapshot?

    @State private var listing: ListingSnapshot?
    @State private var selected: Set<ListingField> = []
    @State private var loading = false
    @State private var error: String?
    @State private var applied = false

    private var current: ListingSnapshot { ListingSnapshot(draft) }
    private var changes: [ListingField] {
        guard let listing else { return [] }
        return listing.changes(from: current).filter { $0 != .status }
    }

    var body: some View {
        Section {
            if let error { Text(error).foregroundStyle(.red) }
            if let closed = listing?.closedLabel {
                Label("Google lists this place as \(closed.lowercased()).", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }
            if let listing {
                if applied {
                    Text("Applied. Save to keep the changes.").foregroundStyle(.secondary)
                } else if changes.isEmpty {
                    Text("Everything matches the listing.").foregroundStyle(.secondary)
                } else {
                    ForEach(changes, id: \.self) { field in
                        changeRow(field, listing)
                    }
                    Button("Apply selected") { apply(listing) }
                        .disabled(selected.isEmpty)
                }
            }
            Button {
                Task { await load() }
            } label: {
                HStack {
                    Label(listing == nil ? "Update from listing" : "Check again", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if loading { ProgressView() }
                }
            }
            .disabled(loading)
        } header: {
            Text(pending != nil && !applied ? "Google listing changed" : "Google listing")
        }
        .onAppear {
            guard listing == nil, let pending else { return }
            show(pending)
        }
    }

    private func changeRow(_ field: ListingField, _ listing: ListingSnapshot) -> some View {
        let on = selected.contains(field)
        return Button {
            if on { selected.remove(field) } else { selected.insert(field) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(field.label).font(.subheadline.weight(.semibold))
                    Text(current.describe(field)).strikethrough().foregroundStyle(.secondary)
                    Text(listing.describe(field))
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func show(_ next: ListingSnapshot) {
        listing = next
        applied = false
        selected = Set(next.changes(from: current).filter { $0 != .status })
        reviewed = next
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            show(ListingSnapshot(try await PlacesClient.details(placeId)))
        } catch {
            self.error = "Couldn't load the Google listing."
        }
    }

    private func apply(_ l: ListingSnapshot) {
        for field in selected {
            switch field {
            case .name: draft.name = l.name
            case .address: draft.address = l.address ?? ""
            case .location:
                draft.lat = l.lat
                draft.lng = l.lng
            case .phone: draft.phone = l.phone ?? ""
            case .website: draft.website = l.website ?? ""
            case .price: draft.priceLevel = l.priceLevel
            case .hours: draft.openingHours = l.openingHours
            case .status: break
            }
        }
        applied = true
    }
}
