import SwiftUI

struct ContentView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        // With pins saved on the phone, open the map straight away while the session
        // is still being checked; only a first-ever launch waits on a spinner.
        if store.session == nil && !store.isCheckingSession {
            SignInView()
        } else if store.session == nil && !store.hasCachedData {
            ProgressView()
        } else {
            MapScreen()
        }
    }
}

struct MapScreen: View {
    @Environment(AppStore.self) private var store
    @State private var selectedID: UUID?
    @State private var cardHeight: CGFloat = 320
    @State private var detent = PresentationDetent.height(320)

    private var compactDetent: PresentationDetent { .height(cardHeight) }
    private var isExpanded: Bool { detent == .large }
    @State private var focusRequest = 0
    @State private var isCentered = false
    @State private var command: MapCommand?
    @State private var locateMode = LocateMode.free
    @State private var isLocating = false
    @State private var outsideDestinationID: UUID?
    @State private var message: String?
    @State private var messageTask: Task<Void, Never>?
    @State private var openedDestinationID: UUID?
    @State private var location = LocationProvider()
    @State private var showsUser = false
    @State private var filters = MapFilters()
    @State private var mapStyle = MapStyleChoice.map
    @State private var showFilters = false
    @State private var query = ""
    @State private var showSearch = false
    @State private var showNav = false
    @State private var showAdd = false
    @State private var editingID: UUID?
    @State private var sheetHeight: CGFloat = 0
    /// Leaves room under the bottom buttons for the Apple Maps logo and Legal link.
    static let controlsBottomPadding: CGFloat = 36

    private var detailOpacity: Double {
        // Follows the live height both ways, so it also fades out as you drag down.
        return min(max(Double(sheetHeight - cardHeight) / 240, 0), 1)
    }
    @State private var mapRendered = false
    @Environment(\.colorScheme) private var colorScheme

    private var visibleRestaurants: [Restaurant] {
        filters.isActive ? store.restaurants.filter(filters.matches) : store.restaurants
    }

    private var selected: Restaurant? {
        store.restaurants.first { $0.id == selectedID }
    }

    // Split in two so the compiler doesn't time out type-checking one huge chain.
    private var mapWithControls: some View {
        RestaurantMapView(
            restaurants: visibleRestaurants,
            destination: store.activeDestination,
            clusteringEnabled: store.clusteringEnabled,
            selectedID: selectedID,
            bottomInset: selectedID == nil ? 0 : cardHeight,
            cardHeight: cardHeight,
            focusRequest: focusRequest,
            command: command,
            showsUserLocation: showsUser,
            style: mapStyle,
            onSelect: { id in
                if id != selectedID { detent = compactDetent }
                selectedID = id
                isCentered = id != nil
            },
            onUserMove: {
                isCentered = false
                locateMode = .free
            },
            onRendered: {
                withAnimation(.easeOut(duration: 0.25)) { mapRendered = true }
            }
        )
        .ignoresSafeArea()
        .overlay {
            if !mapRendered, let id = store.activeDestinationId,
               let snapshot = MapSnapshot.image(for: id, dark: colorScheme == .dark) {
                Image(uiImage: snapshot)
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .onAppear { LaunchTimer.mark("map screen shown") }
        .overlay(alignment: .bottomTrailing) {
            HStack(alignment: .bottom, spacing: 12) {
                if let message { MapMessagePill(text: message).transition(.opacity) }
                GlassEffectContainer(spacing: 12) {
                    VStack(spacing: 12) {
                        MapControlStack(
                            locateMode: locateMode,
                            isLocating: isLocating,
                            locateDisabled: outsideDestinationID == store.activeDestinationId && outsideDestinationID != nil,
                            onReset: resetView,
                            onLocate: { Task { await locateTapped() } }
                        )
                        AddButton { openAdd() }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, Self.controlsBottomPadding)
            // Ride above the place card when it's open.
            .padding(.bottom, selectedID == nil ? 0 : cardHeight)
            .animation(.smooth(duration: 0.25), value: selectedID == nil)
        }
        .overlay(alignment: .bottomLeading) {
            FiltersButton(isActive: filters.isActive) { openFilters() }
                .padding(.horizontal, 16)
                .padding(.bottom, Self.controlsBottomPadding)
                .padding(.bottom, selectedID == nil ? 0 : cardHeight)
                .animation(.smooth(duration: 0.25), value: selectedID == nil)
        }
        .sheet(isPresented: $showFilters) {
            FiltersSheet(
                filters: $filters,
                style: $mapStyle,
                types: store.restaurants.uniqueTags(.type),
                areas: store.restaurants.uniqueTags(.area)
            )
            .presentationDetents([.medium, .large])
        }
        .onChange(of: filters) {
            if let selectedID, !visibleRestaurants.contains(where: { $0.id == selectedID }) {
                self.selectedID = nil
            }
            // Clearing filters leaves the camera where it is (web behaviour).
            if filters.isActive {
                // Let the map swap its pins first, then frame them.
                Task { @MainActor in command = MapCommand(kind: .fitPins) }
            }
        }
        .task(id: store.restaurants.isEmpty ? nil : store.activeDestinationId) {
            await openingView()
        }
    }

    var body: some View {
        mapWithControls
        .overlay(alignment: .top) {
            TopBar(onLogo: { openSheet { showNav = true } }, onSearch: openSearch)
                .padding(.horizontal, 16)
                .padding(.top, 8)
        }
        .sheet(isPresented: $showNav) {
            MainNav(onAdd: {
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    openAdd()
                }
            })
        }

        .overlay {
            if store.isLoading { ProgressView().controlSize(.large) }
        }
        .overlay(alignment: .bottom) {
            if let error = store.errorMessage {
                Text(error)
                    .font(.footnote)
                    .padding()
                    .glassEffect()
                    .padding()
            }
        }
        .onChange(of: store.activeDestinationId) {
            mapRendered = false
            selectedID = nil
            filters = MapFilters()
            locateMode = .free
            message = nil
        }
        .sheet(isPresented: Binding(
            get: { selected != nil || showSearch || showAdd || editingID != nil },
            set: { if !$0 { selectedID = nil; showSearch = false; showAdd = false; editingID = nil } }
        )) {
            if let editingID, let restaurant = store.restaurants.first(where: { $0.id == editingID }) {
                // Edit uses the Add place form in the same sheet, plus Delete.
                NavigationStack {
                    PlaceForm(
                        draft: PlaceDraft(restaurant),
                        editingId: editingID,
                        onSaved: { id in
                            self.editingID = nil
                            detent = compactDetent
                            selectedID = id
                        },
                        onDeleted: {
                            self.editingID = nil
                            selectedID = nil
                        }
                    )
                    .navigationTitle("Edit place")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Cancel") {
                                self.editingID = nil
                                detent = compactDetent
                                selectedID = restaurant.id
                            }
                        }
                    }
                }
                .task { await store.loadTagOptions() }
                .presentationDetents([compactDetent, .large], selection: $detent)
                .presentationDragIndicator(.visible)
            } else if showAdd {
                AddPlaceFlow(
                    onSaved: { id in
                        // Same sheet: shrink from the form to the new place's card.
                        showAdd = false
                        detent = compactDetent
                        selectedID = id
                        isCentered = true
                    },
                    onClose: { showAdd = false }
                )
                .presentationDetents([compactDetent, .large], selection: $detent)
                .presentationDragIndicator(.visible)
            } else if showSearch {
                SearchSheet(
                    restaurants: store.restaurants,
                    query: $query,
                    onPick: { restaurant in
                        // Same sheet: shrink from search to the picked place's card.
                        showSearch = false
                        detent = compactDetent
                        selectedID = restaurant.id
                        isCentered = true
                    },
                    onClose: { showSearch = false }
                )
                .presentationDetents([compactDetent, .large], selection: $detent)
                .presentationDragIndicator(.visible)
            } else if let restaurant = selected {
                ScrollView {
                    PlaceCard(
                        restaurant: restaurant,
                        isCentered: isCentered,
                        onLocate: {
                            // From the full detail sheet, shrink back to the card so the
                            // place is visible on the map above it.
                            if isExpanded { withAnimation { detent = compactDetent } }
                            focusRequest += 1
                            isCentered = true
                        },
                        onToggleFavourite: {
                            Task { await store.setFavourite(restaurant.id, !restaurant.isFavourite) }
                        },
                        onClose: { selectedID = nil },
                        isExpanded: isExpanded,
                        onExpand: { withAnimation { detent = .large } }
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    // Only the card part sets the small detent; the detail below it is
                    // what scrolls into view as the sheet is dragged up.
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        let wasCompact = detent == compactDetent
                        cardHeight = height
                        if wasCompact { detent = compactDetent }
                    }
                    PlaceDetail(restaurant: restaurant, onEdit: {
                        // Same sheet: the detail view turns into the edit form.
                        detent = .large
                        editingID = restaurant.id
                        selectedID = nil
                    })
                    // Invisible at card size, fading in as the sheet is pulled up
                    // (fully visible ~240pt above card height), like Apple Maps.
                    .opacity(detailOpacity)
                    .accessibilityHidden(!isExpanded)
                }
                // The sheet's live height while dragging drives the details' fade.
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sheetHeight = $0 }
                .scrollDisabled(!isExpanded)
                .scrollBounceBehavior(.basedOnSize)
                // One sheet, two heights: the small card and the full detail view.
                // Dragging the card up or tapping ⋯ moves between them.
                .presentationDetents([compactDetent, .large], selection: $detent)
                // Map stays usable behind the small card, like Apple Maps.
                .presentationBackgroundInteraction(.enabled(upThrough: compactDetent))
                .presentationDragIndicator(.visible)
            }
        }
    }

    // Only one sheet can be up at a time, so close the place card before opening filters.
    private func openFilters() {
        openSheet { showFilters = true }
    }

    // Search takes over the shared bottom sheet at full height (the card, if open, morphs into it).
    private func openSearch() {
        detent = .large
        selectedID = nil
        showSearch = true
    }

    // Add place also takes over the shared bottom sheet at full height.
    private func openAdd() {
        detent = .large
        selectedID = nil
        showSearch = false
        showAdd = true
    }

    private func openSheet(_ present: @escaping () -> Void) {
        guard selectedID != nil || showSearch || showAdd || editingID != nil else { present(); return }
        editingID = nil
        selectedID = nil
        showSearch = false
        showAdd = false
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            present()
        }
    }

    private func resetView() {
        command = MapCommand(kind: .resetToAllPins(fallback: store.activeDestination?.coordinate))
        locateMode = .free
    }

    private func show(_ text: String) {
        messageTask?.cancel()
        withAnimation { message = text }
        messageTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation { message = nil }
        }
    }

    // free → centred (pan to you at the current zoom) → nearby (fit your 10 nearest
    // places) → free. Same cycle as the web.
    private func locateTapped() async {
        switch locateMode {
        case .nearby:
            locateMode = .free
        case .centred:
            guard let here = try? await location.location(timeout: 10, maxAge: 120) else {
                show("Couldn't get your location"); return
            }
            guard let radius = Geo.radiusToNearest(10, from: here.coordinate, in: store.restaurants) else {
                show("No places nearby"); return
            }
            command = MapCommand(kind: .fitCircle(center: here.coordinate, radius: radius))
            locateMode = .nearby
        case .free:
            isLocating = true
            defer { isLocating = false }
            do {
                let here = try await location.location(timeout: 10)
                showsUser = true
                if let destination = store.activeDestination?.coordinate,
                   Geo.distance(here.coordinate, destination) > Geo.destinationRadius {
                    outsideDestinationID = store.activeDestinationId
                    show("You are located outside this destination")
                    return
                }
                command = MapCommand(kind: .center(here.coordinate))
                locateMode = .centred
            } catch LocationProvider.Failure.denied {
                show("Location access is off")
            } catch {
                show("Couldn't get your location")
            }
        }
    }

    // Web InitialView: once per destination after its places load, frame you and your
    // 20 nearest places if you're within 50 km; otherwise stay on the destination.
    private func openingView() async {
        guard let destinationID = store.activeDestinationId,
              openedDestinationID != destinationID,
              !store.restaurants.isEmpty else { return }
        openedDestinationID = destinationID
        guard let here = try? await location.location(timeout: 4, maxAge: 120) else { return }
        showsUser = true
        guard store.activeDestinationId == destinationID else { return }
        if let destination = store.activeDestination?.coordinate,
           Geo.distance(here.coordinate, destination) > Geo.destinationRadius {
            outsideDestinationID = destinationID
            return
        }
        guard let radius = Geo.radiusToNearest(20, from: here.coordinate, in: store.restaurants) else { return }
        command = MapCommand(kind: .fitCircle(center: here.coordinate, radius: radius))
        locateMode = .nearby
    }
}
