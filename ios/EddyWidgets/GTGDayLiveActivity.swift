import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Lock screen and Dynamic Island for the grease-the-groove day (notifications spec §9.6): today's sets per program,
/// the next prompt with a countdown, a hold ("Held until 19:30 · Pull day at 17:30"), and "+5 Pull-ups" buttons.
struct GTGDayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GTGDayAttributes.self) { context in
            GTGDayLockScreenView(state: context.state, timeZone: TimeZone(identifier: context.attributes.timezone) ?? .current)
                .padding()
                .activityBackgroundTint(Color.black.opacity(0.6))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            let first = state.programs.first
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Grease the groove", systemImage: "bell.badge").font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let next = state.nextPromptAt, next > .now, state.heldUntil == nil {
                        Text(timerInterval: Date.now...next, countsDown: true).monospacedDigit().frame(maxWidth: 80)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(state.programs) { program in
                            Text("\(program.name) \(program.setsToday) sets · \(program.repsToday) reps").font(.subheadline)
                        }
                        GTGLogButtons(programs: state.programs)
                    }
                }
            } compactLeading: {
                Image(systemName: state.heldUntil == nil ? "bell.badge" : "hand.raised")
            } compactTrailing: {
                Text("\(first?.setsToday ?? 0)").monospacedDigit()
            } minimal: {
                Image(systemName: "bell.badge")
            }
        }
    }
}

private struct GTGDayLockScreenView: View {
    let state: GTGDayAttributes.ContentState
    let timeZone: TimeZone

    var body: some View {
        let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
        VStack(alignment: .leading, spacing: 6) {
            Label("Grease the groove", systemImage: "bell.badge").font(.headline)
            if let summary = state.finishedSummary {
                Text(summary).font(.subheadline)
            } else {
                ForEach(state.programs) { program in
                    Text("\(program.name) \(program.setsToday) sets · \(program.repsToday) reps").font(.subheadline)
                }
                if let until = state.heldUntil {
                    Text("Held until \(until.formatted(style))" + (state.holdReason.map { " · \($0)" } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                } else if let next = state.nextPromptAt, next > .now {
                    HStack(spacing: 4) {
                        Text("Next prompt \(next.formatted(style)) ·")
                        Text(timerInterval: Date.now...next, countsDown: true).monospacedDigit()
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                GTGLogButtons(programs: state.programs)
            }
        }
    }
}

/// "+5 Pull-ups": logs one set at the program's reps, without a prompt.
private struct GTGLogButtons: View {
    let programs: [GTGDayAttributes.Program]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(programs) { program in
                Button(intent: LogGTGSetIntent(programId: program.id)) {
                    Text("+\(program.repsPerSet) \(program.name)").lineLimit(1)
                }
            }
        }
        .buttonStyle(.bordered)
        .font(.subheadline.weight(.semibold))
        .tint(.white)
    }
}
