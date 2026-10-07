import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Lock screen and Dynamic Island for the live workout (notifications spec §8.1): always the one thing to do now
/// (`WorkoutActivityNow`: the next set and its target, the rest countdown, "Go" once the rest is over, all sets done,
/// or the finished summary) and one big tick that does it: log the set as prescribed and start the rest, or end the
/// rest. Secondary fine-line buttons: Skip set; +N s and Pause or Resume while resting. Buttons run
/// `LiveActivityIntent`s in the app's process.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LiveActivityLockScreen {
                WorkoutLockScreenView(context: context)
                    .padding(16)
            }
        } dynamicIsland: { context in
            let now = WorkoutActivityNow.make(context.state, isStale: context.isStale)
            let workoutId = context.attributes.workoutId
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        ActivityEyebrow(now.eyebrow)
                        Text(now.title).font(.eddy(.headline)).lineLimit(1)
                    }
                    .padding(.leading, 4)
                    .islandStyle()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    WorkoutClock(now: now, state: context.state)
                        .font(.eddy(.countdown))
                        .frame(maxWidth: 110, alignment: .trailing)
                        .padding(.trailing, 4)
                        .islandStyle()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            if let detail = now.detail {
                                Text(detail).font(.eddy(.body)).lineLimit(2)
                            }
                            if let footnote = now.footnote {
                                Text(footnote).font(.eddy(.caption)).foregroundStyle(.ink2).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                        WorkoutSecondaryButtons(now: now, workoutId: workoutId, height: 40)
                        WorkoutTickButton(now: now, workoutId: workoutId, side: 52)
                    }
                    .padding(.horizontal, 4)
                    .islandStyle()
                }
            } compactLeading: {
                Image(systemName: WorkoutLiveActivity.symbol(now.kind)).islandStyle()
            } compactTrailing: {
                WorkoutCompactText(now: now, state: context.state).islandStyle()
            } minimal: {
                Group {
                    if now.kind == .rest {
                        WorkoutClock(now: now, state: context.state).font(.eddy(.caption)).frame(maxWidth: 36)
                    } else {
                        Image(systemName: WorkoutLiveActivity.symbol(now.kind))
                    }
                }
                .islandStyle()
            }
        }
    }

    static func symbol(_ kind: WorkoutActivityNow.Kind) -> String {
        switch kind {
        case .set: "dumbbell"
        case .rest: "timer"
        case .restPaused: "pause"
        case .go: "play"
        case .allDone, .finished: "checkmark"
        }
    }
}

/// The compact island's trailing text: the countdown while resting, else "3/4", "W1/2" or the paused time.
private struct WorkoutCompactText: View {
    let now: WorkoutActivityNow
    let state: WorkoutActivityAttributes.ContentState

    var body: some View {
        if now.kind == .rest {
            WorkoutClock(now: now, state: state).font(.eddy(.caption, weight: .bold)).frame(maxWidth: 44)
        } else if now.kind == .finished {
            Image(systemName: "checkmark")
        } else {
            Text(now.compact).font(.eddy(.caption, weight: .bold)).lineLimit(1).frame(maxWidth: 56)
        }
    }
}

/// The rest countdown, the paused remaining time, or "11/18" sets.
private struct WorkoutClock: View {
    let now: WorkoutActivityNow
    let state: WorkoutActivityAttributes.ContentState

    var body: some View {
        if now.kind == .rest, let end = now.restEndsAt {
            Text(timerInterval: Date.now...max(Date.now, end), countsDown: true)
        } else if now.kind == .restPaused {
            Text(WorkoutActivityNow.clock(now.restRemainingS ?? 0))
        } else {
            Text("\(state.completedSets)/\(state.totalSets)")
        }
    }
}

private struct WorkoutLockScreenView: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>

    var body: some View {
        let state = context.state
        let now = WorkoutActivityNow.make(state, isStale: context.isStale)
        let workoutId = context.attributes.workoutId
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                ActivityEyebrow(context.attributes.workoutName)
                Spacer()
                if now.kind != .finished {
                    Text("\(state.completedSets)/\(state.totalSets) sets ·")
                        .font(.eddy(.caption)).foregroundStyle(.ink2)
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.eddy(.caption)).foregroundStyle(.ink2)
                        .frame(maxWidth: 64, alignment: .trailing)
                }
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    ActivityEyebrow(now.eyebrow)
                    if now.kind == .rest || now.kind == .restPaused {
                        WorkoutClock(now: now, state: state).font(.eddy(.timer)).tracking(EddyTextStyle.timer.tracking)
                    } else {
                        Text(now.title).font(.eddy(.title)).lineLimit(1)
                    }
                    if let detail = now.detail {
                        Text(detail).font(.eddy(.body)).lineLimit(2)
                    }
                    if let footnote = now.footnote {
                        Text(footnote).font(.eddy(.caption)).foregroundStyle(.ink2).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                WorkoutTickButton(now: now, workoutId: workoutId, side: 64)
            }
            if now.kind == .rest, let end = now.restEndsAt, let total = state.restTotalS, total > 0 {
                RestProgressBar(range: end.addingTimeInterval(-Double(total))...end)
            }
            if !now.secondary.isEmpty {
                HStack(spacing: 8) {
                    WorkoutSecondaryButtons(now: now, workoutId: workoutId, height: 32)
                    Spacer()
                }
            }
        }
    }
}

/// The one big tick: `CompleteSetIntent` for the set the activity shows, or `SkipIntent` (no set) to end the rest.
/// Finished shows the green checked box, which does nothing; with every set ticked there is none (finish in the app).
private struct WorkoutTickButton: View {
    let now: WorkoutActivityNow
    let workoutId: String
    let side: CGFloat

    var body: some View {
        switch now.tick {
        case .completeSet(let setId)?:
            Button(intent: CompleteSetIntent(workoutId: workoutId, setId: setId)) { TickBlock(side: side) }
                .buttonStyle(.plain)
                .accessibilityLabel(now.tickLabel)
        case .endRest?:
            Button(intent: SkipIntent(workoutId: workoutId, setId: nil)) { TickBlock(side: side) }
                .buttonStyle(.plain)
                .accessibilityLabel(now.tickLabel)
        case nil:
            if now.kind == .finished {
                TickBlock(side: side, filled: false).accessibilityHidden(true)
            }
        }
    }
}

/// Skip set; +N s and Pause or Resume while resting.
private struct WorkoutSecondaryButtons: View {
    let now: WorkoutActivityNow
    let workoutId: String
    let height: CGFloat

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(now.secondary.enumerated()), id: \.offset) { _, action in
                button(action)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func button(_ action: WorkoutActivityNow.Secondary) -> some View {
        switch action {
        case .skipSet(let setId):
            Button(intent: SkipIntent(workoutId: workoutId, setId: setId)) {
                OutlineBlock(height: height) { Image(systemName: "forward") }
            }
            .accessibilityLabel("Skip set")
        case .addRest(let seconds):
            Button(intent: AdjustRestIntent(workoutId: workoutId, seconds: seconds)) {
                OutlineBlock(height: height) { Text("+\(seconds)s") }
            }
            .accessibilityLabel("Add \(seconds) seconds")
        case .pauseRest:
            Button(intent: ToggleRestPauseIntent(workoutId: workoutId)) {
                OutlineBlock(height: height) { Image(systemName: "pause") }
            }
            .accessibilityLabel("Pause rest")
        case .resumeRest:
            Button(intent: ToggleRestPauseIntent(workoutId: workoutId)) {
                OutlineBlock(height: height) { Image(systemName: "play") }
            }
            .accessibilityLabel("Resume rest")
        }
    }
}
