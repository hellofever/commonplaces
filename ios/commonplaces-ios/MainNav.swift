import Supabase
import SwiftUI

// Mirrors the web's mobile menu: views, Add place, Destination, Settings, build footer.
// Anything not built for iOS yet is a visible placeholder.
struct MainNav: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onAdd: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    navRow("Map", systemImage: "map", current: true)
                    navRow("List", systemImage: "list.bullet", current: false)
                    navRow("Sheet", systemImage: "tablecells", current: false)
                }

                Section {
                    PrimaryButton("Add place", systemImage: "plus") {
                        dismiss()
                        onAdd()
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section {
                    NavigationLink {
                        DestinationPicker { dismiss() }
                    } label: {
                        LabeledContent {
                            Text(store.activeDestination?.name ?? "None")
                        } label: {
                            Label("Destination", systemImage: "mappin.and.ellipse")
                        }
                    }
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }

                Section {
                } footer: {
                    Text(buildLabel).frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .navigationTitle("Commonplaces")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
        }
    }

    private func navRow(_ title: String, systemImage: String, current: Bool) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
                .font(.title3.bold())
                .foregroundStyle(current ? .primary : .secondary)
            Spacer()
            if current {
                Image(systemName: "checkmark").foregroundStyle(Color(uiColor: TypeColor.logoRed))
            } else {
                Text("Coming soon").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private var buildLabel: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
    }
}

struct DestinationPicker: View {
    @Environment(AppStore.self) private var store
    let onPicked: () -> Void

    var body: some View {
        List(store.destinations) { destination in
            Button {
                Task { await store.switchDestination(to: destination.id) }
                onPicked()
            } label: {
                HStack {
                    Text(destination.name).foregroundStyle(.primary)
                    Spacer()
                    if destination.id == store.activeDestinationId {
                        Image(systemName: "checkmark").foregroundStyle(Color(uiColor: TypeColor.logoRed))
                    }
                }
            }
        }
        .navigationTitle("Destination")
    }
}

enum AppearanceChoice: String, CaseIterable, Identifiable {
    case light = "Light", dark = "Dark", system = "System"
    var id: String { rawValue }
    var colorScheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @AppStorage("appearance") private var appearance = AppearanceChoice.system
    @State private var isSyncing = false
    @State private var listingProgress: String?
    @State private var listingResult: String?

    /// "Last synced 12 min ago · 19 Dec 2026, 1:52 pm"
    static func lastSyncedLabel(_ date: Date?, now: Date) -> String {
        guard let date else { return "Not synced yet" }
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        let ago = switch minutes {
        case ..<1: "just now"
        case ..<60: "\(minutes) min ago"
        case ..<(24 * 60): "\(minutes / 60) hr ago"
        default: "\(minutes / (24 * 60)) d ago"
        }
        let stamp = date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
        return "Last synced \(ago) · \(stamp)"
    }

    private func checkListings() async {
        listingProgress = "…"
        let result = await store.checkAllListings { done, total in
            listingProgress = "\(done)/\(total)"
        }
        listingProgress = nil
        listingResult = result.changed == 1
            ? "Checked \(result.checked) places. 1 has a changed listing."
            : "Checked \(result.checked) places. \(result.changed) have changed listings."
    }

    var body: some View {
        List {
            Section("General") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppearanceChoice.allCases) { Text($0.rawValue).tag($0) }
                }
            }

            Section {
                Button {
                    Task {
                        isSyncing = true
                        await store.refresh(force: true)
                        isSyncing = false
                    }
                } label: {
                    HStack {
                        Text("Sync now")
                        Spacer()
                        if isSyncing { ProgressView() }
                    }
                }
                if store.listingsAvailable {
                    Button {
                        Task { await checkListings() }
                    } label: {
                        HStack {
                            Text("Check all listings")
                            Spacer()
                            if let listingProgress {
                                Text(listingProgress).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                    .disabled(listingProgress != nil)
                }
            } header: {
                Text("Database")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    // Re-evaluates every 30s so "x min ago" stays current.
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(Self.lastSyncedLabel(store.lastSyncedAt, now: context.date))
                    }
                    if store.listingsAvailable {
                        Text(listingResult ?? "Check all listings compares every place in this destination with its Google listing. Changed places show a “Listing changed” pill.")
                    }
                }
            }

            Section("Map") {
                Toggle("Cluster nearby pins", isOn: Binding(
                    get: { store.clusteringEnabled },
                    set: { value in Task { await store.setClustering(value) } }
                ))
            }

            Section {
                placeholder("Destination", systemImage: "mappin.and.ellipse")
                placeholder("Tag Manager", systemImage: "tag")
            } footer: {
                Text("Editing destinations and tags is web-only for now.")
            }

            Section {
                Button("Sign out", role: .destructive) {
                    Task { await store.signOut() }
                }
            } footer: {
                if let email = store.session?.user.email { Text("Signed in as \(email)") }
            }
        }
        .navigationTitle("Settings")
    }

    private func placeholder(_ title: String, systemImage: String) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            Text("Coming soon").font(.caption).foregroundStyle(.tertiary)
        }
        .foregroundStyle(.secondary)
    }
}
