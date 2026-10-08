import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Lock screen and Dynamic Island for the live workout (notifications spec §8.1): always the one thing to do now
/// (`WorkoutActivityNow`: the next set and its target, the rest countdown, "Go" once the rest is over, all sets done,
/// a timed set's hold, or the finished summary) and one big tick that does it: log the set as prescribed and start the
/// rest, end the rest, or stop the hold. Secondary fine-line buttons: Skip set; +N s and Pause or Resume while resting.
/// Buttons run `LiveActivityIntent`s in the app's process.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            WorkoutLockScreen(attributes: context.attributes, state: context.state, isStale: context.isStale)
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
                                Text(footnote).font(.eddy(.caption)).activitySecondary().lineLimit(1)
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
                    if now.kind == .rest || now.kind == .hold || now.kind == .switchSides {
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
        case .hold, .holdOver: "stopwatch"
        case .switchSides: "arrow.left.arrow.right"
        case .allDone, .finished: "checkmark"
        }
    }
}

/// The compact island's trailing text: the countdown while resting or holding, else "3/4", "W1/2" or the paused time.
private struct WorkoutCompactText: View {
    let now: WorkoutActivityNow
    let state: WorkoutActivityAttributes.ContentState

    var body: some View {
        if now.kind == .rest || now.kind == .hold || now.kind == .switchSides {
            WorkoutClock(now: now, state: state).font(.eddy(.caption, weight: .bold)).frame(maxWidth: 44)
        } else if now.kind == .finished {
            Image(systemName: "checkmark")
        } else {
            Text(now.compact).font(.eddy(.caption, weight: .bold)).lineLimit(1).frame(maxWidth: 56)
        }
    }
}

/// The rest or hold countdown (a hold without a target counts up), the paused remaining time, or "11/18" sets.
private struct WorkoutClock: View {
    let now: WorkoutActivityNow
    let state: WorkoutActivityAttributes.ContentState

    var body: some View {
        if now.kind == .rest, let end = now.restEndsAt {
            let start = Date.now   // one read: two could straddle a clock step and make an invalid range (a trap)
            Text(timerInterval: start...max(start, end), countsDown: true)
        } else if now.kind == .hold, let end = now.holdEndsAt {
            let start = Date.now
            Text(timerInterval: start...max(start, end), countsDown: true)
        } else if now.kind == .switchSides, let next = now.holdStartedAt, let end = now.holdEndsAt {
            // The next side's: its full time until the switch ends, then counting down.
            Text(timerInterval: next...max(next, end), countsDown: true)
        } else if now.kind == .hold || now.kind == .switchSides, let started = now.holdStartedAt {
            Text(timerInterval: started...Date.distantFuture, countsDown: false)
        } else if now.kind == .restPaused {
            Text(WorkoutActivityNow.clock(now.restRemainingS ?? 0))
        } else {
            Text("\(state.completedSets)/\(state.totalSets)")
        }
    }
}

/// The lock screen presentation. It must fit the 160 pt a Live Activity gets (spec §7.12): the type is capped at
/// xLarge (`LiveActivityLockScreen`), every line is one line, and while resting the workout line gives way to the timer.
struct WorkoutLockScreen: View {
    let attributes: WorkoutActivityAttributes
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        LiveActivityLockScreen {
            WorkoutLockScreenView(attributes: attributes, state: state, isStale: isStale)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
    }
}

private struct WorkoutLockScreenView: View {
    let attributes: WorkoutActivityAttributes
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        let now = WorkoutActivityNow.make(state, isStale: isStale)
        let workoutId = attributes.workoutId
        let resting = now.kind == .rest || now.kind == .restPaused || now.kind == .hold || now.kind == .switchSides
        VStack(alignment: .leading, spacing: 8) {
            // The workout line; while resting the timer, its bar and the rest buttons take the room.
            if !resting {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    ActivityEyebrow(attributes.workoutName)
                    Spacer()
                    if now.kind != .finished {
                        Text("\(state.completedSets)/\(state.totalSets) sets ·")
                            .font(.eddy(.caption)).activitySecondary().lineLimit(1)
                        Text(attributes.startedAt, style: .timer)
                            .font(.eddy(.caption)).activitySecondary().lineLimit(1)
                            .frame(maxWidth: 64, alignment: .trailing)
                    }
                }
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    ActivityEyebrow(now.eyebrow)
                    if resting {
                        // `timer` at a lock-screen size: the 46 pt role would not leave room for the rest of it.
                        WorkoutClock(now: now, state: state)
                            .font(.eddyFixed(size: WorkoutLockScreen.timerSize, weight: .light))
                            .tracking(WorkoutLockScreen.timerSize * EddyTextStyle.timer.trackingFraction)
                            .lineLimit(1)
                    } else {
                        Text(now.title).font(.eddy(.title)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    if let detail = now.detail {
                        Text(detail).font(.eddy(.body)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    if let footnote = now.footnote {
                        Text(footnote).font(.eddy(.caption)).activitySecondary().lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                // Skip set sits beside the tick; the rest buttons go on the bar's line.
                if !resting && !now.secondary.isEmpty {
                    WorkoutSecondaryButtons(now: now, workoutId: workoutId, height: 40)
                }
                WorkoutTickButton(now: now, workoutId: workoutId, side: 60)
            }
            if resting {
                HStack(alignment: .center, spacing: 8) {
                    if now.kind == .rest, let end = now.restEndsAt, let total = state.restTotalS, total > 0 {
                        RestProgressBar(range: end.addingTimeInterval(-Double(total))...end)
                    } else if now.kind == .hold || now.kind == .switchSides, let start = now.holdStartedAt,
                              let end = now.holdEndsAt, end > start {
                        RestProgressBar(range: start...end)
                    } else {
                        Spacer()
                    }
                    WorkoutSecondaryButtons(now: now, workoutId: workoutId, height: 32)
                }
            }
        }
    }
}

extension WorkoutLockScreen {
    /// The rest countdown on the lock screen.
    static let timerSize: CGFloat = 34
}

/// The one big tick: `CompleteSetIntent` for the set the activity shows, `SkipIntent` (no set) to end the rest, or
/// `StopHoldIntent` to stop a hold.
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
        case .stopHold(let setId, let switching)?:
            Button(intent: StopHoldIntent(workoutId: workoutId, setId: setId, switching: switching)) { TickBlock(side: side) }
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
