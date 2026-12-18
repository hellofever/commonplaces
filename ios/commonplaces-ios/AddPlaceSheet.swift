import SwiftUI

struct AddButton: View {
    let action: () -> Void

    var body: some View {
        GlassCircleButton(systemImage: "plus", iconColor: .accentColor, label: "Add place", action: action)
    }
}
