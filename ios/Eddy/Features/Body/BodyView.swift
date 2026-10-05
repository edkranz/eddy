import SwiftUI

enum BodySegment: String, CaseIterable, Identifiable {
    case recovery, measurements, photos
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recovery: "Recovery"
        case .measurements: "Measurements"
        case .photos: "Photos"
        }
    }
}

/// Body tab: Recovery (M3), Measurements (M2) and progress photos. Skills live in Train.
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
                .padding(.bottom, 8)
                .accessibilityIdentifier("bodySegment")
                Group {
                    switch segment {
                    case .recovery: RecoveryView()
                    case .measurements: MeasurementsView()
                    case .photos: ProgressPhotosView()
                    }
                }
                // Segment content sits close under the picker, the same on every segment.
                .contentMargins(.top, 8, for: .scrollContent)
            }
            // Measurements is a grouped list; the picker area matches it.
            .background(segment == .measurements ? Color(.systemGroupedBackground) : Color(.systemBackground))
            .navigationTitle("Body")
        }
    }
}
