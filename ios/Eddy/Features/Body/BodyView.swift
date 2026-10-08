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
        EddyTabStack {
            VStack(spacing: 0) {
                // Grey Ledger §7.9: the segments as chips (inactive hairline-bordered, active inverse).
                EddyChips(options: BodySegment.allCases, selection: $segment) { $0.title }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, EddyLayout.gutter)
                    .padding(.bottom, 4)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("bodySegment")
                Group {
                    switch segment {
                    case .recovery: RecoveryView()
                    case .measurements: MeasurementsView()
                    case .photos: ProgressPhotosView()
                    }
                }
                // Segment content sits close under the chips, the same on every segment.
                .contentMargins(.top, 8, for: .scrollContent)
                .scrollsToTopOnTabReselect()
            }
            .eddyScreen()
            // The tab's name, as on Train: it stays put while the chips switch the segment underneath.
            .navigationTitle("Body")
            .settingsToolbar()
        }
    }
}
