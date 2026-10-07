import SwiftUI

/// The minimised live workout, above the tab bar on every tab: the name, the workout clock and, while resting, the
/// rest countdown. Tapping it brings the workout back full screen. Paper under a 1 pt ink rule, like the rest panel.
/// Both clocks are system-drawn timer texts: nothing here redraws once a second.
struct WorkoutResumeBar: View {
    let name: String
    let startedAt: Date
    let rest: RestTimerState
    let onResume: () -> Void
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        Button(action: onResume) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).eddyText(.label).lineLimit(1)
                    Text(startedAt, style: .timer).eddyText(.caption).foregroundStyle(palette.ink2)
                }
                Spacer(minLength: 8)
                if let restText {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(rest.isPaused ? "Rest · paused" : "Rest").eddyText(.micro).foregroundStyle(palette.ink2)
                        restText.eddyText(.data).monospacedDigit()
                    }
                }
                Image(systemName: "chevron.up")
                    .font(.eddy(.label))
                    .foregroundStyle(palette.ink)
            }
            .padding(.horizontal, EddyLayout.gutter)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: EddyLayout.minTap)
            .background(palette.paper)
            .overlay(alignment: .top) { EddyRule(.frame) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Resume workout")
        .accessibilityValue(name)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("resumeWorkout")
    }

    /// The rest countdown while one runs (counted down by the system), or the frozen time left while paused.
    private var restText: Text? {
        if rest.isPaused { return Text(RestTimerBar.clock(rest.remaining(at: .now))) }
        guard let endsAt = rest.endsAt, endsAt > .now else { return nil }
        return Text(timerInterval: Date.now...endsAt, countsDown: true)
    }
}
