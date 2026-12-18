import SwiftUI

// The Commonplaces mark (web public/cp-logo.svg): a folded map whose middle panel is
// brand red, outlined in the text colour so it follows light/dark mode.
struct LogoMark: View {
    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }

            var fold = Path()
            fold.addLines([p(8, 18), p(8, 2), p(16, 6), p(16, 22), p(8, 18)])
            context.fill(fold, with: .color(Color(uiColor: TypeColor.logoRed)))

            var outline = Path()
            outline.addLines([p(1, 6), p(1, 22), p(8, 18), p(16, 22), p(23, 18), p(23, 2), p(16, 6), p(8, 2), p(1, 6)])
            outline.closeSubpath()
            context.stroke(outline, with: .foreground, style: StrokeStyle(lineWidth: 2 * s, lineCap: .round, lineJoin: .round))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("Commonplaces")
    }
}

// Top of the map: logo (opens the main nav) on the left, search on the right,
// each its own round glass button.
struct TopBar: View {
    let onLogo: () -> Void
    let onSearch: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            GlassCircleButton(label: "Menu", action: onLogo) {
                LogoMark().foregroundStyle(.primary).frame(width: 24, height: 24)
            }
            Spacer(minLength: 0)
            DestinationMenu()
            Spacer(minLength: 0)
            GlassCircleButton(systemImage: "magnifyingglass", label: "Search", action: onSearch)
        }
    }
}

// Centre of the top bar: the active destination, tap to switch (native menu).
struct DestinationMenu: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Menu {
            Picker("Destination", selection: Binding(
                get: { store.activeDestinationId },
                set: { id in if let id { Task { await store.switchDestination(to: id) } } }
            )) {
                ForEach(store.destinations) { destination in
                    Text(destination.name).tag(Optional(destination.id))
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(store.activeDestination?.name ?? "Destination")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .frame(height: 48)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("Destination")
        .accessibilityValue(store.activeDestination?.name ?? "None")
    }
}

extension Restaurant {
    // Port of web lib/search.ts: name, address or any tag name, case-insensitive.
    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return name.localizedCaseInsensitiveContains(q)
            || (address ?? "").localizedCaseInsensitiveContains(q)
            || allTags.contains { $0.name.localizedCaseInsensitiveContains(q) }
    }
}
