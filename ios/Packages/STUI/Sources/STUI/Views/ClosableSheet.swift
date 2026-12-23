import SwiftUI

/// A screen shown as a sheet: its own navigation, and an "x" that closes it.
struct ClosableSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            content.toolbar { CloseToolbarItem { dismiss() } }
        }
    }
}

/// The "x" that closes a sheet without anything to save.
struct CloseToolbarItem: ToolbarContent {
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(action: action) { Image(systemName: "xmark") }
                .accessibilityLabel(Text("Cerrar"))
        }
    }
}
