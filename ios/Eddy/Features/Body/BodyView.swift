import SwiftUI

/// Body tab. M2 ships the Measurements content; M3 adds a Recovery segment and M5 a Skills segment.
struct BodyView: View {
    var body: some View {
        NavigationStack {
            MeasurementsView()
        }
    }
}
