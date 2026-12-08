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
            // The chips ride under the bar as the segment's own bar, not above it in a stack: the navigation bar only
            // follows a scroll view at the root of the screen, and collapses the large title into itself as it scrolls.
            .safeAreaBar(edge: .top, spacing: 0) {
                // Grey Ledger §7.9: the segments as chips (inactive hairline-bordered, active inverse).
                VStack(spacing: 0) {
                    // The big title is pinned with the chips, so it never scrolls up through the bar's buttons.
                    EddyPinnedTitle("Body")
                    EddyChips(options: BodySegment.allCases, selection: $segment) { $0.title }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, EddyLayout.gutter)
                        .padding(.bottom, 4)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("bodySegment")
                }
                // Paper under the chips and no scroll edge effect: either, reaching up into the bar, hid the large title.
                .background(.paper, ignoresSafeAreaEdges: [])
            }
            .scrollEdgeEffectHidden(true, for: .top)
            .eddyScreen()
            // The tab's name, as on Train: it stays put while the chips switch the segment underneath.
            .navigationTitle("")
            // Inline and blank: the big title is `EddyPinnedTitle`, pinned above the chips.
            .navigationBarTitleDisplayMode(.inline)
            .diagnosticsScreen("Body")
            .settingsToolbar()
        }
    }
}
