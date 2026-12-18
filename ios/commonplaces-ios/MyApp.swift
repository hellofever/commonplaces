import SwiftUI

@main
struct CommonplacesApp: App {
    @State private var store = AppStore()
    @AppStorage("appearance") private var appearance = AppearanceChoice.system

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .task { await store.watchAuth() }
                .preferredColorScheme(appearance.colorScheme)
                // Brand red is the app's primary colour (replaces iOS's default blue).
                .tint(Color.accentColor)
        }
    }
}
