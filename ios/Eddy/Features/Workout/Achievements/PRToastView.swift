import SwiftUI

/// The PR toast's slot over the top of the live workout's set list. Empty (and untouchable) when no toast is up; the
/// list underneath never moves. A toast slides down (fades with Reduce Motion), stays `duration`, and goes on a tap.
struct PRToastOverlay: View {
    let tracker: PRTracker
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// On screen this long; longer while VoiceOver reads it.
    static func duration(voiceOver: Bool) -> Duration { voiceOver ? .seconds(6) : .milliseconds(2500) }

    var body: some View {
        ZStack(alignment: .top) {
            if let toast = tracker.toast {
                Button { tracker.dismiss(toast.id) } label: { PRToastCard(toast: toast) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Dismisses")
                    .accessibilityIdentifier("prToast")
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    // The countdown exists only while a toast is up.
                    .task(id: toast.id) {
                        try? await Task.sleep(for: Self.duration(voiceOver: UIAccessibility.isVoiceOverRunning))
                        guard !Task.isCancelled else { return }
                        tracker.dismiss(toast.id)
                    }
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0.3), value: tracker.toast?.id)
        .padding(.horizontal, EddyLayout.gutter)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

/// One PR: the trophy in an inverse block, "PR · Heaviest weight", the exercise and the set, then the other records.
struct PRToastCard: View {
    let toast: PRToast
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "trophy.fill")
                .font(.eddyIcon(size: 17, weight: .semibold))
                .foregroundStyle(palette.inverseFg)
                .frame(width: 36, height: 36)
                .background(palette.inverseBg)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("PR · \(toast.headline)")
                    .eddyText(.caption, weight: .semibold)
                    .foregroundStyle(.ink)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(toast.exerciseName).eddyText(.headline).lineLimit(1)
                    Text(toast.setText).eddyText(.headline, weight: .bold).fixedSize()
                }
                .foregroundStyle(.ink)
                if !toast.details.isEmpty {
                    Text(toast.details.joined(separator: " · "))
                        .eddyText(.caption)
                        .foregroundStyle(.ink2)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { EddyCardSurface(radius: EddyRadius.floating, floating: true) }   // Ledger depth, like the rest card
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(toast.announcement)
    }
}
