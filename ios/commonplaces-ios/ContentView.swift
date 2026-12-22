import CoreLocation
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
    /// A tapped stack of overlapping pins, listed in the shared sheet.
    @State private var stackIDs: [UUID]?
    @State private var sheetHeight: CGFloat = 0
    /// Leaves room under the bottom buttons for the Apple Maps logo and Legal link.
    static let controlsBottomPadding: CGFloat = 36

    private var detailOpacity: Double {
        // Follows the live height both ways, so it also fades out as you drag down.
        return min(max(Double(sheetHeight - cardHeight) / 240, 0), 1)
    }
    @State private var mapRendered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    private var visibleRestaurants: [Restaurant] {
        filters.isActive ? store.restaurants.filter(filters.matches) : store.restaurants
    }

    private var selected: Restaurant? {
        store.restaurants.first { $0.id == selectedID }
    }

    private var stackedRestaurants: [Restaurant] {
        (stackIDs ?? []).compactMap { id in store.restaurants.first { $0.id == id } }
    }

    private var stackDetent: PresentationDetent { .height(StackSheet.height(rows: stackedRestaurants.count)) }

    /// How much of the bottom of the map the sheet covers (the card or the stack list),
    /// so the map buttons ride above it.
    private var bottomCover: CGFloat {
        if selectedID != nil { return cardHeight }
        if stackIDs != nil { return StackSheet.height(rows: stackedRestaurants.count) }
        return 0
    }

    // Split in two so the compiler doesn't time out type-checking one huge chain.
    private var mapWithControls: some View {
        RestaurantMapView(
            restaurants: visibleRestaurants,
            destination: store.activeDestination,
            clusteringEnabled: store.clusteringEnabled,
            selectedID: selectedID,
            bottomInset: bottomCover,
            cardHeight: cardHeight,
            focusRequest: focusRequest,
            command: command,
            showsUserLocation: showsUser,
            style: mapStyle,
            // Other pins turn into dots while the selected place is centred; moving the
            // map (isCentered off) brings them back.
            focusMode: selectedID != nil && isCentered,
            onSelect: { id in
                if id != selectedID { detent = compactDetent }
                if id != nil { stackIDs = nil }
                selectedID = id
                isCentered = id != nil
            },
            onStackTap: { ids in openStack(ids) },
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
            .padding(.bottom, bottomCover)
            .animation(.smooth(duration: 0.25), value: bottomCover == 0)
        }
        .overlay(alignment: .bottomLeading) {
            FiltersButton(isActive: filters.isActive) { openFilters() }
                .padding(.horizontal, 16)
                .padding(.bottom, Self.controlsBottomPadding)
                .padding(.bottom, bottomCover)
                .animation(.smooth(duration: 0.25), value: bottomCover == 0)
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
        // Keep a warm location fix while the app is open so Locate is instant.
        .onAppear { location.startWarming() }
        .onChange(of: scenePhase) { _, phase in
            phase == .active ? location.startWarming() : location.stopWarming()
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
            stackIDs = nil
            filters = MapFilters()
            locateMode = .free
            message = nil
        }
        .sheet(isPresented: Binding(
            get: { selected != nil || showSearch || showAdd || editingID != nil || stackIDs != nil },
            set: { if !$0 { selectedID = nil; showSearch = false; showAdd = false; editingID = nil; stackIDs = nil } }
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
            } else if stackIDs != nil {
                StackSheet(
                    restaurants: stackedRestaurants,
                    onPick: { restaurant in
                        // Same sheet: shrink from the list to the picked place's card,
                        // centred with the other pins as dots.
                        stackIDs = nil
                        detent = compactDetent
                        selectedID = restaurant.id
                        isCentered = true
                    },
                    onClose: { stackIDs = nil }
                )
                .presentationDetents([stackDetent, .large], selection: $detent)
                .presentationBackgroundInteraction(.enabled(upThrough: stackDetent))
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
                        onExpand: { withAnimation { detent = .large } },
                        pendingListing: store.pendingListing(for: restaurant.id),
                        onReviewListing: { edit(restaurant) }
                    )
                    // Re-check the Google listing if it's over 30 days old.
                    .task(id: restaurant.id) { await store.checkListingIfDue(restaurant) }
                    .fixedSize(horizontal: false, vertical: true)
                    // Only the card part sets the small detent; the detail below it is
                    // what scrolls into view as the sheet is dragged up.
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        let wasCompact = detent == compactDetent
                        cardHeight = height
                        if wasCompact { detent = compactDetent }
                    }
                    PlaceDetail(restaurant: restaurant, onEdit: { edit(restaurant) })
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
        stackIDs = nil
        showSearch = true
    }

    // Add place also takes over the shared bottom sheet at full height.
    private func openAdd() {
        detent = .large
        selectedID = nil
        stackIDs = nil
        showSearch = false
        showAdd = true
    }

    private func openSheet(_ present: @escaping () -> Void) {
        guard selectedID != nil || showSearch || showAdd || editingID != nil || stackIDs != nil else { present(); return }
        editingID = nil
        stackIDs = nil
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
            guard let here = await currentLocation() else { return }
            showsUser = true
            if let destination = store.activeDestination?.coordinate,
               Geo.distance(here.coordinate, destination) > Geo.destinationRadius {
                outsideDestinationID = store.activeDestinationId
                show("You are located outside this destination")
                return
            }
            // With a place selected, frame you and it together above the card.
            let pin = selected?.coordinate
            command = locateCommand(here.coordinate, pin: pin)
            locateMode = .centred
            refineLocate(from: here, pin: pin)
        }
    }

    // A stack of overlapping pins opens as a list in the shared sheet (web MapStackCard);
    // a place's card, if open, turns into it.
    private func openStack(_ ids: [UUID]) {
        selectedID = nil
        showSearch = false
        stackIDs = ids
        detent = .height(StackSheet.height(rows: ids.count))
    }

    // Same sheet: the place turns into the edit form.
    private func edit(_ restaurant: Restaurant) {
        detent = .large
        editingID = restaurant.id
        selectedID = nil
    }

    private func locateCommand(_ here: CLLocationCoordinate2D, pin: CLLocationCoordinate2D?) -> MapCommand {
        if let pin { return MapCommand(kind: .fitBoth(here, pin)) }
        return MapCommand(kind: .center(here))
    }

    /// The warm fix straight away if it's under a minute old; otherwise wait for GPS.
    private func currentLocation() async -> CLLocation? {
        if let quick = location.recent(maxAge: 60) { return quick }
        isLocating = true
        defer { isLocating = false }
        do {
            return try await location.location(timeout: 10)
        } catch LocationProvider.Failure.denied {
            show("Location access is off")
        } catch {
            show("Couldn't get your location")
        }
        return nil
    }

    /// After an instant locate from a slightly old fix, move again if a fresh fix
    /// lands more than 30 m away.
    private func refineLocate(from here: CLLocation, pin: CLLocationCoordinate2D?) {
        guard -here.timestamp.timeIntervalSinceNow > 2 else { return }
        Task {
            guard let fresh = try? await location.location(timeout: 5),
                  Geo.distance(fresh.coordinate, here.coordinate) > 30,
                  locateMode == .centred else { return }
            command = locateCommand(fresh.coordinate, pin: pin)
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
