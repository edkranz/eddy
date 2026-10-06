import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Lock screen and Dynamic Island for the live workout (notifications spec §8.1): the next set with Done set and Skip,
/// the rest countdown with Pause, +/− and Skip rest, "Go" once the rest is over (the content is stale), and a summary
/// when the workout is finished. Buttons run `LiveActivityIntent`s in the app's process.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            WorkoutLockScreenView(context: context)
                .padding()
                .activityBackgroundTint(Color.black.opacity(0.6))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            let stale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(Self.headline(state, stale: stale), systemImage: Self.symbol(state, stale: stale))
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if state.phase == .resting, !stale, let end = state.restEndsAt {
                        Text(timerInterval: Date.now...max(Date.now, end), countsDown: true)
                            .monospacedDigit().font(.title2.bold()).frame(maxWidth: 90, alignment: .trailing)
                    } else if state.phase == .restPaused, let remaining = state.restRemainingS {
                        Text(Self.clock(remaining)).monospacedDigit().font(.title2.bold())
                    } else {
                        Text("\(state.completedSets)/\(state.totalSets)").monospacedDigit().font(.title3)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Self.detail(state)).font(.subheadline).lineLimit(1)
                        WorkoutActivityButtons(attributes: context.attributes, state: state, stale: stale)
                    }
                }
            } compactLeading: {
                Image(systemName: Self.symbol(state, stale: stale))
            } compactTrailing: {
                if state.phase == .resting, !stale, let end = state.restEndsAt {
                    Text(timerInterval: Date.now...max(Date.now, end), countsDown: true)
                        .monospacedDigit().frame(maxWidth: 44)
                } else if state.phase == .restPaused, let remaining = state.restRemainingS {
                    Text(Self.clock(remaining)).monospacedDigit()
                } else if state.phase == .finished {
                    Image(systemName: "checkmark")
                } else {
                    Text(state.target ?? state.setLabel).lineLimit(1).frame(maxWidth: 64)
                }
            } minimal: {
                Image(systemName: Self.symbol(state, stale: stale))
            }
        }
    }

    static func symbol(_ state: WorkoutActivityAttributes.ContentState, stale: Bool) -> String {
        switch state.phase {
        case .resting: stale ? "play.fill" : "timer"
        case .restPaused: "pause.fill"
        case .finished: "checkmark.circle.fill"
        case .ready: "dumbbell.fill"
        }
    }

    static func headline(_ state: WorkoutActivityAttributes.ContentState, stale: Bool) -> String {
        switch state.phase {
        case .resting: stale ? "Go" : "Rest"
        case .restPaused: "Rest paused"
        case .finished: "Workout done"
        case .ready: state.exerciseName
        }
    }

    /// The line under the headline: the next set while resting, the target when ready.
    static func detail(_ state: WorkoutActivityAttributes.ContentState) -> String {
        switch state.phase {
        case .finished:
            return state.summary ?? ""
        case .ready:
            return [state.setLabel, state.target].compactMap { $0 }.joined(separator: " · ")
        case .resting, .restPaused:
            return "Next: " + [state.exerciseName, state.setLabel, state.target].compactMap { $0 }.joined(separator: " · ")
        }
    }

    static func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct WorkoutLockScreenView: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>

    var body: some View {
        let state = context.state
        let stale = context.isStale
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(WorkoutLiveActivity.headline(state, stale: stale),
                      systemImage: WorkoutLiveActivity.symbol(state, stale: stale))
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if state.phase == .resting, !stale, let end = state.restEndsAt {
                    Text(timerInterval: Date.now...max(Date.now, end), countsDown: true)
                        .monospacedDigit().font(.title.bold()).frame(maxWidth: 110, alignment: .trailing)
                } else if state.phase == .restPaused, let remaining = state.restRemainingS {
                    Text(WorkoutLiveActivity.clock(remaining)).monospacedDigit().font(.title.bold())
                }
            }
            if state.phase == .resting, !stale, let end = state.restEndsAt, let total = state.restTotalS, total > 0 {
                ProgressView(timerInterval: end.addingTimeInterval(-Double(total))...end, countsDown: true) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .tint(.white)
            }
            Text(WorkoutLiveActivity.detail(state)).font(.subheadline).lineLimit(2)
            if state.phase == .ready, let previous = state.previous {
                Text(previous).font(.caption).foregroundStyle(.secondary)
            }
            if state.phase != .finished {
                HStack {
                    Text("\(state.completedSets) of \(state.totalSets) sets")
                    Text(context.attributes.startedAt, style: .timer).monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if state.phase == .ready, let nextUp = state.nextUp {
                    Text(nextUp).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            WorkoutActivityButtons(attributes: context.attributes, state: state, stale: stale)
        }
    }
}

/// Ready (or rest over): Done set · Skip. Resting: Pause · +N s · Skip rest. Paused: Resume · Skip rest.
private struct WorkoutActivityButtons: View {
    let attributes: WorkoutActivityAttributes
    let state: WorkoutActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        let workoutId = attributes.workoutId
        HStack(spacing: 8) {
            switch state.phase {
            case .resting where !stale:
                Button(intent: ToggleRestPauseIntent(workoutId: workoutId)) { Label("Pause", systemImage: "pause.fill") }
                Button(intent: AdjustRestIntent(workoutId: workoutId, seconds: state.restAdjustS)) {
                    Text("+\(state.restAdjustS) s")
                }
                Button(intent: SkipIntent(workoutId: workoutId, setId: nil)) { Label("Skip rest", systemImage: "forward.fill") }
            case .restPaused:
                Button(intent: ToggleRestPauseIntent(workoutId: workoutId)) { Label("Resume", systemImage: "play.fill") }
                Button(intent: SkipIntent(workoutId: workoutId, setId: nil)) { Label("Skip rest", systemImage: "forward.fill") }
            case .finished:
                EmptyView()
            default:
                if let setId = state.nextSetId {
                    Button(intent: CompleteSetIntent(workoutId: workoutId, setId: setId)) {
                        Label("Done set", systemImage: "checkmark")
                    }
                    Button(intent: SkipIntent(workoutId: workoutId, setId: setId)) { Label("Skip", systemImage: "forward") }
                }
            }
        }
        .buttonStyle(.bordered)
        .font(.subheadline.weight(.semibold))
        .tint(.white)
    }
}
