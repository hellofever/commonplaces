import SwiftUI

// The "map card": shown in a small sheet when a pin is tapped (web RestaurantCardContent).
struct PlaceCard: View {
    let restaurant: Restaurant
    let isCentered: Bool
    let onLocate: () -> Void
    let onToggleFavourite: () -> Void
    let onClose: () -> Void
    var isExpanded = false
    var onExpand: () -> Void = {}
    /// Set when Google's listing changed since it was last reviewed.
    var pendingListing: ListingSnapshot? = nil
    var onReviewListing: () -> Void = {}

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            pills
            if let pendingListing { listingPill(pendingListing) }
            if !restaurant.tags.isEmpty {
                infoRow(systemImage: "tag", text: restaurant.tags.map(\.name).joined(separator: ", "))
                    .font(.caption)
            }
            if let address = restaurant.address, !address.isEmpty {
                infoRow(systemImage: "mappin", text: address)
                    .font(.subheadline.weight(.medium))
            }
            openStatus
            if let url = GoogleMapsURL.forPlace(restaurant) {
                HStack(spacing: 8) {
                    PrimaryButton("Open in Google Maps", systemImage: "mappin.and.ellipse") {
                        openURL(url)
                    }
                    if !isExpanded { moreButton }
                }
                .padding(.top, 4)
            } else if !isExpanded {
                moreButton.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        // The sheet already adds the home-indicator space below, so keep this small to
        // make the bottom gap look the same as the top.
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Grows the card into the full detail sheet (same as dragging it up).
    private var moreButton: some View {
        Button(action: onExpand) {
            Image(systemName: "ellipsis")
                .font(.system(size: 18, weight: .bold))
                .frame(width: 48, height: 48)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .overlay(Circle().strokeBorder(.primary.opacity(0.1)))
        .accessibilityLabel("More details")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 4) {
            Text(restaurant.name)
                .font(.title3.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 12)
            // Three 48pt hit areas, touching, to keep the header compact.
            HStack(spacing: 0) {
                iconButton(isCentered ? "location.fill" : "location", active: isCentered, label: "Centre on place", action: onLocate)
                iconButton(restaurant.isFavourite ? "star.fill" : "star", active: restaurant.isFavourite, label: "Favourite", action: onToggleFavourite)
                iconButton("xmark", active: false, label: "Close", action: onClose)
            }
            // Let the last button's hit area run into the card's side padding.
            .padding(.trailing, -12)
        }
    }

    private func iconButton(_ systemImage: String, active: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(active ? Color(uiColor: TypeColor.logoRed) : .secondary)
                .frame(width: 48, height: 48)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // Opens the edit form, where the changes can be reviewed and applied.
    private func listingPill(_ listing: ListingSnapshot) -> some View {
        Button(action: onReviewListing) {
            Label(listing.closedLabel.map { "Google: \($0.lowercased()) · Review" } ?? "Listing changed · Review",
                  systemImage: "arrow.triangle.2.circlepath")
                .font(.caption.weight(.semibold))
                .foregroundStyle(listing.closedLabel == nil ? Color.orange : Color.red)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background((listing.closedLabel == nil ? Color.orange : Color.red).opacity(0.15), in: .capsule)
        }
        .buttonStyle(.plain)
        .frame(minHeight: 48, alignment: .leading)
        .contentShape(.rect)
    }

    private var pills: some View {
        FlowLayout(spacing: 6) {
            ForEach(restaurant.types) { type in
                HStack(spacing: 4) {
                    if let icon = RestaurantPinView.icon(named: type.icon) {
                        Image(uiImage: icon).resizable().renderingMode(.template).frame(width: 12, height: 12)
                    }
                    Text(type.name)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Color(uiColor: .systemBackground))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(uiColor: TypeColor.pill(type.color)), in: .capsule)
            }
            ForEach(restaurant.areas) { area in
                Label(area.name, systemImage: "mappin")
                    .labelStyle(.titleAndIcon)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.15)))
            }
        }
    }

    private var openStatus: some View {
        let status = OpeningHours.status(restaurant.openingHours)
        return HStack(spacing: 6) {
            Image(systemName: "storefront.fill")
                .font(.system(size: 13))
                .foregroundStyle(color(status.iconTone))
            Text(status.label)
                .foregroundStyle(color(status.textTone))
        }
        .font(.subheadline.weight(.medium))
    }

    private func infoRow(systemImage: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage).foregroundStyle(.tertiary)
            Text(text).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func color(_ tone: OpenStatus.Tone) -> Color {
        switch tone {
        case .green: .green
        case .amber: .orange
        case .red: .red
        case .neutral: .primary
        }
    }
}

// Wraps pills onto new lines like CSS flex-wrap.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
