import SwiftUI

enum MapStyleChoice: String, CaseIterable, Identifiable {
    case map = "Map", satellite = "Satellite"
    var id: String { rawValue }
}

struct MapFilters: Equatable {
    var types: Set<UUID> = []
    var areas: Set<UUID> = []

    var isActive: Bool { !types.isEmpty || !areas.isEmpty }

    // OR within a facet, AND across facets (same as web).
    func matches(_ r: Restaurant) -> Bool {
        (types.isEmpty || r.types.contains { types.contains($0.id) })
            && (areas.isEmpty || r.areas.contains { areas.contains($0.id) })
    }
}

struct FiltersSheet: View {
    @Binding var filters: MapFilters
    @Binding var style: MapStyleChoice
    let types: [Tag]
    let areas: [Tag]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Picker("View", selection: $style) {
                        ForEach(MapStyleChoice.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    section("Type", tags: types, selection: $filters.types)
                    section("Area", tags: areas, selection: $filters.areas)
                }
                .padding(20)
            }
            .navigationTitle("Map filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") { filters = MapFilters() }
                        .disabled(!filters.isActive)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, tags: [Tag], selection: Binding<Set<UUID>>) -> some View {
        if !tags.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline)
                FlowLayout(spacing: 8) {
                    ForEach(tags) { tag in
                        let on = selection.wrappedValue.contains(tag.id)
                        Button {
                            if on { selection.wrappedValue.remove(tag.id) } else { selection.wrappedValue.insert(tag.id) }
                        } label: {
                            HStack(spacing: 5) {
                                if tag.kind == .type, let icon = RestaurantPinView.icon(named: tag.icon) {
                                    Image(uiImage: icon).resizable().renderingMode(.template).frame(width: 13, height: 13)
                                }
                                Text(tag.name)
                            }
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .foregroundStyle(on ? Color(uiColor: .systemBackground) : .primary)
                            .background(on ? pillColor(tag) : Color.clear, in: .capsule)
                            .overlay(Capsule().strokeBorder(.primary.opacity(on ? 0 : 0.15)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func pillColor(_ tag: Tag) -> Color {
        tag.kind == .type ? Color(uiColor: TypeColor.pill(tag.color)) : .primary
    }
}

struct FiltersButton: View {
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        GlassCircleButton(systemImage: "line.3.horizontal.decrease", label: "Filters", action: action)
            .accessibilityValue(isActive ? "On" : "Off")
            .overlay(alignment: .topTrailing) {
                if isActive {
                    Circle().fill(Color.accentColor).frame(width: 9, height: 9).offset(x: -10, y: 10)
                        .allowsHitTesting(false)
                }
            }
    }
}

// The map's round floating buttons (Logo, Search, Filters, Add place): 48pt
// interactive Liquid Glass circles.
struct GlassCircleButton<Content: View>: View {
    let label: String
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    init(label: String, action: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.action = action
        self.content = content
    }

    var body: some View {
        Button(action: action) {
            content()
                .frame(width: 48, height: 48)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }
}

extension GlassCircleButton where Content == AnyView {
    init(systemImage: String, iconColor: Color = .primary, label: String, action: @escaping () -> Void) {
        self.init(label: label, action: action) {
            AnyView(
                Image(systemName: systemImage)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(iconColor)
            )
        }
    }
}

extension Array where Element == Restaurant {
    /// Unique tags of one kind across these places, A–Z (only values actually in use).
    func uniqueTags(_ kind: TagKind) -> [Tag] {
        var seen = Set<UUID>()
        return flatMap(\.allTags)
            .filter { $0.kind == kind && seen.insert($0.id).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
