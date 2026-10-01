import SwiftUI

/// Placeholder until M2 (measurements), M3 (recovery heatmap) and M5 (skills).
struct BodyView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Body", systemImage: "figure.arms.open",
                                   description: Text("Recovery heatmap, skills and measurements are coming."))
                .navigationTitle("Body")
        }
    }
}
