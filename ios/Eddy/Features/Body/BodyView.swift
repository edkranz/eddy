import SwiftUI

enum BodySegment: String, CaseIterable, Identifiable {
    case recovery, measurements
    var id: String { rawValue }
    var title: String { self == .recovery ? "Recovery" : "Measurements" }
}

/// Body tab (spec §10): Recovery (M3) and Measurements (M2). M5 adds a Skills segment between the two.
struct BodyView: View {
    @State private var segment: BodySegment = .recovery

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Section", selection: $segment) {
                    ForEach(BodySegment.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .accessibilityIdentifier("bodySegment")
                switch segment {
                case .recovery: RecoveryView()
                case .measurements: MeasurementsView()
                }
            }
            .navigationTitle("Body")
        }
    }
}
