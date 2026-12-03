import SwiftUI

/// Under the workout's stats: the coach changed the plan while it was running. Says what moved and that what the
/// athlete has started stays as it was. [OK] dismisses it; the changed exercises keep their marker.
struct CoachChangedBanner: View {
    let notice: WorkoutSession.CoachChangeNotice
    let onShow: () -> Void
    let onDismiss: () -> Void
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onShow) {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your coach updated this session").eddyText(.label)
                        Text(Self.detail(notice)).eddyText(.caption).foregroundStyle(palette.ink2)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Scrolls to the changed exercise")
            .accessibilityIdentifier("showCoachChanged")
            EddyButton("OK", kind: .secondary, size: .small, fullWidth: false, action: onDismiss)
                .accessibilityIdentifier("dismissCoachChanged")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background { EddyCardSurface() }
        .padding(.horizontal, EddyLayout.cardMargin)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("coachChangedBanner")
    }

    /// "2 added, 1 removed. Exercises you've started stay as they are."
    static func detail(_ notice: WorkoutSession.CoachChangeNotice) -> String {
        var parts: [String] = []
        if notice.added > 0 { parts.append("\(notice.added) added") }
        if notice.removed > 0 { parts.append("\(notice.removed) removed") }
        if parts.isEmpty { parts.append("Order changed") }
        return parts.joined(separator: ", ") + ". Exercises you've started stay as they are."
    }
}

/// "Coach changed" on an exercise the coach's change brought in.
struct CoachChangedMarker: View {
    var body: some View {
        Text("Coach changed")
            .eddyText(.micro)
            .foregroundStyle(.ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay { Rectangle().strokeBorder(.ink, lineWidth: EddyStroke.frame) }
    }
}
