import SwiftUI

// Port of the web Add place flow (AddRestaurantFlow + RestaurantForm), shown in the
// map's shared bottom sheet: search Google Places → pick a result (or add manually)
// → form prefilled from Places → save. On save the sheet shrinks to the new place's card.
struct AddPlaceFlow: View {
    @Environment(AppStore.self) private var store
    let onSaved: (UUID) -> Void
    let onClose: () -> Void

    @State private var query = ""
    @State private var results: [PlacesClient.SearchResult] = []
    @State private var searched = false
    @State private var loading = false
    @State private var searchError: String?
    @FocusState private var searchFocused: Bool

    nonisolated private struct ManualEntry: Hashable {}

    var body: some View {
        // Results and "add manually" push the form with iOS's standard slide.
        NavigationStack {
            searchStep
                .navigationTitle("Add place")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { closeButton }
                .navigationDestination(for: PlacesClient.SearchResult.self) { result in
                    PlaceResultLoader(result: result, onSaved: onSaved)
                        .toolbar { closeButton }
                }
                .navigationDestination(for: ManualEntry.self) { _ in
                    PlaceForm(draft: PlaceDraft(), onSaved: onSaved)
                        .navigationTitle("Add place")
                        .toolbar { closeButton }
                }
        }
        .task { await store.loadTagOptions() }
    }

    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Close", systemImage: "xmark", role: .close, action: onClose)
        }
    }

    private var searchStep: some View {
        List {
            Section {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search for a restaurant…", text: $query)
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .onSubmit { Task { await runSearch() } }
                }
                NavigationLink("Or add manually", value: ManualEntry())
            }

            if loading {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            } else if let searchError {
                Text(searchError).foregroundStyle(.secondary)
            } else if searched && results.isEmpty {
                Text("No matches. Try a different search or add manually.").foregroundStyle(.secondary)
            } else if !results.isEmpty {
                Section("Results") {
                    ForEach(results) { result in
                        NavigationLink(value: result) {
                            VStack(alignment: .leading, spacing: 2) {
                                // Label colours (white in dark mode, black in light),
                                // not the red accent.
                                Text(result.name).font(.headline).foregroundStyle(.primary)
                                Text(result.address).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .onAppear { if results.isEmpty { searchFocused = true } }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        loading = true
        searchError = nil
        defer { loading = false }
        do {
            results = try await PlacesClient.search(q, near: store.activeDestination)
            searched = true
        } catch {
            searchError = error.localizedDescription
        }
    }
}

// The pushed screen for a picked result: checks for a duplicate, loads Place
// details, then shows the prefilled form.
struct PlaceResultLoader: View {
    @Environment(AppStore.self) private var store
    let result: PlacesClient.SearchResult
    let onSaved: (UUID) -> Void

    private enum Phase { case loading, duplicate(Restaurant), form(PlaceDraft), failed(String) }
    @State private var phase = Phase.loading

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .duplicate(let existing):
                ContentUnavailableView {
                    Label("Already on your list", systemImage: "checkmark.circle")
                } description: {
                    Text("\(existing.name) is already saved.")
                } actions: {
                    PrimaryButton("Show it", systemImage: "mappin.and.ellipse") { onSaved(existing.id) }
                        .padding(.horizontal, 40)
                }
            case .form(let draft):
                PlaceForm(draft: draft, onSaved: onSaved)
            case .failed(let message):
                ContentUnavailableView("Couldn't load this place", systemImage: "exclamationmark.triangle",
                                       description: Text(message))
            }
        }
        .navigationTitle(result.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard case .loading = phase else { return }
        if let existing = await store.existingRestaurant(placeId: result.placeId) {
            phase = .duplicate(existing)
            return
        }
        do {
            let d = try await PlacesClient.details(result.placeId)
            phase = .form(PlaceDraft(
                name: d.name,
                address: d.address,
                lat: d.lat,
                lng: d.lng,
                phone: d.phone ?? "",
                website: d.website ?? "",
                priceLevel: d.priceLevel,
                openingHours: d.openingHours,
                googlePlaceId: d.placeId,
                typeSuggestion: PlacesClient.suggestedTypeName(for: d.primaryType) ?? "",
                addedListing: ListingSnapshot(d)
            ))
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

struct PlaceDraft {
    var name = ""
    var address = ""
    var lat: Double?
    var lng: Double?
    var phone = ""
    var website = ""
    var priceLevel: Int?
    var openingHours: [OpeningPeriod]?
    var googlePlaceId: String?
    var notes = ""
    var typeIds: [UUID] = []
    var tagIds: [UUID] = []
    var areaIds: [UUID] = []
    var primaryTypeId: UUID?
    var typeSuggestion = ""
    /// The Google listing a new place was filled from: saved as its listing baseline.
    var addedListing: ListingSnapshot?

    // Same rules as the web form: name, 1–3 Types, at least one Area.
    var isReady: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (1...3).contains(typeIds.count)
            && !areaIds.isEmpty
    }

    /// The Type that colours the pin: the chosen one if still selected, else the first.
    var resolvedPrimaryType: UUID? {
        if let primaryTypeId, typeIds.contains(primaryTypeId) { return primaryTypeId }
        return typeIds.first
    }
}

extension PlaceDraft {
    /// Prefills the form with a saved place (edit flow).
    init(_ r: Restaurant) {
        self.init(
            name: r.name,
            address: r.address ?? "",
            lat: r.lat,
            lng: r.lng,
            phone: r.phone ?? "",
            website: r.website ?? "",
            priceLevel: r.priceLevel,
            openingHours: r.openingHours,
            googlePlaceId: r.googlePlaceId,
            notes: r.notes ?? "",
            typeIds: r.types.map(\.id),
            tagIds: r.tags.map(\.id),
            areaIds: r.areas.map(\.id),
            primaryTypeId: r.primaryTag?.id
        )
    }
}

struct PlaceForm: View {
    @Environment(AppStore.self) private var store
    @State private var draft: PlaceDraft
    let onSaved: (UUID) -> Void
    /// Set when editing an existing place: saving updates it, and Delete appears.
    var editingId: UUID?
    var onDeleted: () -> Void = {}

    init(draft: PlaceDraft, editingId: UUID? = nil, onSaved: @escaping (UUID) -> Void, onDeleted: @escaping () -> Void = {}) {
        _draft = State(initialValue: draft)
        self.editingId = editingId
        self.onSaved = onSaved
        self.onDeleted = onDeleted
    }
    @State private var saving = false
    @State private var error: String?
    @State private var confirmingDelete = false
    @State private var deleting = false
    /// The Google listing reviewed in this form, recorded as the baseline on save.
    @State private var reviewedListing: ListingSnapshot?

    private func options(_ kind: TagKind) -> [Tag] { store.tagOptions.filter { $0.kind == kind } }

    var body: some View {
        Form {
            if let editingId, let placeId = draft.googlePlaceId, store.listingsAvailable {
                ListingUpdateSection(placeId: placeId, pending: store.pendingListing(for: editingId),
                                     draft: $draft, reviewed: $reviewedListing)
            }

            Section("Name") {
                TextField("Name", text: $draft.name)
            }

            TagPickerSection(title: "Type", kind: .type, options: options(.type), selection: $draft.typeIds,
                             maxSelections: 3, initialQuery: draft.typeSuggestion)
            if draft.typeIds.count > 1 {
                Section("Primary type (colours the map pin)") {
                    Picker("Primary type", selection: Binding(
                        get: { draft.resolvedPrimaryType },
                        set: { draft.primaryTypeId = $0 }
                    )) {
                        ForEach(options(.type).filter { draft.typeIds.contains($0.id) }) {
                            Text($0.name).tag(Optional($0.id))
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            TagPickerSection(title: "Tags", kind: .tags, options: options(.tags), selection: $draft.tagIds)
            TagPickerSection(title: "Area", kind: .area, options: options(.area), selection: $draft.areaIds)

            Section("Address") {
                TextField("Address", text: $draft.address, axis: .vertical)
                if let lat = draft.lat, let lng = draft.lng {
                    LabeledContent("Location", value: String(format: "%.5f, %.5f", lat, lng))
                        .foregroundStyle(.secondary)
                } else {
                    Text("No map location (it won't get a pin)").font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section("Contact") {
                TextField("Phone", text: $draft.phone).keyboardType(.phonePad)
                TextField("Website", text: $draft.website)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section("Price") {
                Picker("Price", selection: $draft.priceLevel) {
                    Text("–").tag(Int?.none)
                    ForEach(1...4, id: \.self) { Text(String(repeating: "$", count: $0)).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
            }

            Section("Notes") {
                TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(3...8)
            }

            Section {
                if let error { Text(error).foregroundStyle(.red) }
            } footer: {
                if !draft.isReady {
                    Text("Needs a name, 1–3 types and at least one area.")
                }
            }

            if editingId != nil {
                Section {
                    Button("Delete place", role: .destructive) { confirmingDelete = true }
                        .frame(maxWidth: .infinity)
                        .disabled(deleting)
                }
            }
        }
        // Floats over the form's bottom edge; the form scrolls underneath it.
        .safeAreaInset(edge: .bottom) { saveButton }
        .confirmationDialog("Delete \(draft.name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete place", role: .destructive) { Task { await delete() } }
        } message: {
            Text("This removes it and its photos for everyone. It can't be undone.")
        }
    }

    private var saveButton: some View {
        PrimaryButton(saving ? "Saving…" : "Save place", systemImage: "checkmark") {
            Task { await save() }
        }
        .disabled(!draft.isReady || saving)
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private func delete() async {
        guard let editingId else { return }
        deleting = true
        defer { deleting = false }
        do {
            try await store.deleteRestaurant(editingId)
            onDeleted()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save() async {
        guard let destinationId = store.activeDestinationId else { return }
        saving = true
        error = nil
        defer { saving = false }
        func blankToNil(_ s: String) -> String? {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        let new = NewRestaurant(
            name: draft.name.trimmingCharacters(in: .whitespaces),
            destinationId: destinationId,
            primaryTagId: draft.resolvedPrimaryType,
            lat: draft.lat,
            lng: draft.lng,
            address: blankToNil(draft.address),
            phone: blankToNil(draft.phone),
            website: blankToNil(draft.website),
            priceLevel: draft.priceLevel,
            openingHours: draft.openingHours?.map(OpeningPeriodPayload.init),
            googlePlaceId: draft.googlePlaceId,
            notes: blankToNil(draft.notes)
        )
        do {
            let tagIds = draft.typeIds + draft.tagIds + draft.areaIds
            if let editingId {
                try await store.saveRestaurant(editingId, new, tagIds: tagIds)
                if let reviewedListing { await store.acknowledgeListing(editingId, reviewedListing) }
                onSaved(editingId)
            } else {
                let id = try await store.addRestaurant(new, tagIds: tagIds)
                if let listing = draft.addedListing { await store.acknowledgeListing(id, listing) }
                onSaved(id)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// Web TagPicker: tap pills to select, type to filter, and create a new one inline.
struct TagPickerSection: View {
    @Environment(AppStore.self) private var store
    let title: String
    let kind: TagKind
    let options: [Tag]
    @Binding var selection: [UUID]
    var maxSelections: Int? = nil
    var initialQuery = ""
    @State private var query = ""
    @State private var creating = false

    private var filtered: [Tag] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? options : options.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var canCreate: Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return !q.isEmpty && !options.contains { $0.name.caseInsensitiveCompare(q) == .orderedSame }
    }

    var body: some View {
        Section {
            TextField("Search or create \(title.lowercased())", text: $query)
                .autocorrectionDisabled()
            FlowLayout(spacing: 8) {
                ForEach(filtered) { tag in
                    let on = selection.contains(tag.id)
                    Button { toggle(tag) } label: {
                        Text(tag.name)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(on ? Color(uiColor: .systemBackground) : .primary)
                            .background(on ? fill(tag) : .clear, in: .capsule)
                            .overlay(Capsule().strokeBorder(.primary.opacity(on ? 0 : 0.15)))
                    }
                    .buttonStyle(.plain)
                }
            }
            if canCreate {
                Button {
                    Task { await create() }
                } label: {
                    Label("Create “\(query.trimmingCharacters(in: .whitespaces))”", systemImage: "plus")
                }
                .disabled(creating)
            }
        } header: {
            HStack {
                Text(title)
                Spacer()
                if let maxSelections { Text("\(selection.count)/\(maxSelections)") }
            }
        }
        .onAppear { if query.isEmpty { query = initialQuery } }
    }

    private func fill(_ tag: Tag) -> Color {
        kind == .type ? Color(uiColor: TypeColor.pill(tag.color)) : .primary
    }

    private func toggle(_ tag: Tag) {
        if let i = selection.firstIndex(of: tag.id) {
            selection.remove(at: i)
        } else if maxSelections.map({ selection.count < $0 }) ?? true {
            selection.append(tag.id)
        }
    }

    private func create() async {
        creating = true
        defer { creating = false }
        let name = query.trimmingCharacters(in: .whitespaces)
        if let tag = try? await store.createTag(kind: kind, name: name) {
            if maxSelections.map({ selection.count < $0 }) ?? true { selection.append(tag.id) }
            query = ""
        }
    }
}
