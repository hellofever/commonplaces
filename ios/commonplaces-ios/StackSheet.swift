import SwiftUI

// Places in a tapped stack of overlapping pins, listed in the shared bottom sheet
// (web: MapStackCard). Picking one shrinks the sheet to that place's card.
struct StackSheet: View {
    let restaurants: [Restaurant]
    let onPick: (Restaurant) -> Void
    let onClose: () -> Void

    static let headerHeight: CGFloat = 76
    static let rowHeight: CGFloat = 72
    /// Rows visible at the small height; more scroll (or drag the sheet up).
    static let visibleRows = 4

    /// The sheet's small height for a stack of `rows` places.
    static func height(rows: Int) -> CGFloat {
        headerHeight + CGFloat(min(max(rows, 1), visibleRows)) * rowHeight + 8
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(restaurants.count) places here")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close", systemImage: "xmark", role: .close, action: onClose)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
            }
            .frame(height: 48)
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 8)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(restaurants) { restaurant in
                        Button { onPick(restaurant) } label: {
                            StackRow(restaurant: restaurant)
                        }
                        .buttonStyle(.plain)
                        if restaurant.id != restaurants.last?.id {
                            Divider().padding(.leading, 64)
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

// One stacked place: its pin (Type colour and icon), name and Type, address and
// whether it's open. The whole row is the tap target (72pt).
private struct StackRow: View {
    let restaurant: Restaurant

    var body: some View {
        let hue = restaurant.primaryTag?.color
        let status = OpeningHours.status(restaurant.openingHours)
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Color(uiColor: TypeColor.pin(hue)))
                Circle().strokeBorder(.white, lineWidth: 2)
                if let icon = RestaurantPinView.icon(named: restaurant.primaryTag?.icon) {
                    Image(uiImage: icon)
                        .resizable()
                        .renderingMode(.template)
                        .foregroundStyle(.white)
                        .frame(width: 14, height: 14)
                }
            }
            .frame(width: 28, height: 28)
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(restaurant.name)
                        .font(.headline)
                        .lineLimit(1)
                    if let type = restaurant.primaryTag {
                        Text(type.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color(uiColor: TypeColor.label(type.color)))
                            .lineLimit(1)
                    }
                }
                if let address = restaurant.address, !address.isEmpty {
                    Text(address)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(status.label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(color(status.textTone))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 24)
        .frame(minHeight: StackSheet.rowHeight)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func color(_ tone: OpenStatus.Tone) -> Color {
        switch tone {
        case .green: .green
        case .amber: .orange
        case .red: .red
        case .neutral: .secondary
        }
    }
}
