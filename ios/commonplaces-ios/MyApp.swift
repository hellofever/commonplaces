import SwiftUI

@main
struct CommonplacesApp: App {
    @State private var store = AppStore()
    @AppStorage("appearance") private var appearance = AppearanceChoice.system
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .task { await store.watchAuth() }
                .preferredColorScheme(appearance.colorScheme)
                // Brand red is the app's primary colour (replaces iOS's default blue).
                .tint(Color.accentColor)
                // Coming back to the app: ask Supabase what changed and download only that.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active, store.session != nil {
                        Task { await store.refresh() }
                    }
                }
        }
    }
}
