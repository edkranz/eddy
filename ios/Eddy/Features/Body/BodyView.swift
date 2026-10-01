import SwiftUI

enum BodySegment: String, CaseIterable, Identifiable {
    case recovery, skills, measurements
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recovery: "Recovery"
        case .skills: "Skills"
        case .measurements: "Measurements"
        }
    }
}

/// Body tab (spec §10): Recovery (M3), Skills (M5) and Measurements (M2).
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
                case .skills: SkillsView()
                case .measurements: MeasurementsView()
                }
            }
            .navigationTitle("Body")
        }
    }
}
