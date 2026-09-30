import SwiftUI

/// Placeholder until M9 (protein tracking).
struct FuelView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Fuel", systemImage: "fork.knife",
                                   description: Text("Protein tracking is coming."))
                .navigationTitle("Fuel")
        }
    }
}
