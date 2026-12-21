import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Lock screen and Dynamic Island for the grease-the-groove day (notifications spec §9.6): today's sets per program
/// against today's prompts, the countdown to the next prompt (or the hold: "Held until 19:30 · Pull day at 17:30"), and
/// a tick per program that logs one set at its reps (`LogGTGSetIntent`, no `prompt_at`).
struct GTGDayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GTGDayAttributes.self) { context in
            GTGDayLockScreen(now: GTGDayActivityNow.make(context.state, isStale: context.isStale),
                             timeZone: TimeZone(identifier: context.attributes.timezone) ?? .current)
        } dynamicIsland: { context in
            let now = GTGDayActivityNow.make(context.state, isStale: context.isStale)
            let timeZone = TimeZone(identifier: context.attributes.timezone) ?? .current
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ActivityEyebrow("Grease the groove").padding(.leading, 4).islandStyle()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    GTGCountdown(status: now.status, dueSince: now.dueSince)
                        .font(.eddy(.headline, weight: .bold))
                        .frame(maxWidth: 110, alignment: .trailing)
                        .padding(.trailing, 4)
                        .islandStyle()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        GTGStatusLine(status: now.status, timeZone: timeZone)
                        GTGRows(now: now, tickSide: 44)
                    }
                    .padding(.horizontal, 4)
                    .islandStyle()
                }
            } compactLeading: {
                Image(systemName: Self.symbol(now.status)).islandStyle()
            } compactTrailing: {
                Group {
                    if now.countdownTo != nil {
                        GTGCountdown(status: now.status, dueSince: now.dueSince).font(.eddy(.caption, weight: .bold)).frame(maxWidth: 44)
                    } else if let first = context.state.programs.first {
                        Text("\(first.setsToday)").font(.eddy(.caption, weight: .bold))
                    }
                }
                .islandStyle()
            } minimal: {
                Image(systemName: Self.symbol(now.status)).islandStyle()
            }
        }
    }

    static func symbol(_ status: GTGDayActivityNow.Status) -> String {
        switch status {
        case .held: "hand.raised"
        case .finished: "checkmark"
        // Out of prompts short of the target: no tick.
        case .outOfPrompts: "bell.slash"
        case .due: "bell"
        case .next, .none: "repeat"
        }
    }
}

/// The countdown to the next prompt; once it has passed, the time since it came due (counting up, "Due" alone when
/// that is unknown); nothing otherwise.
private struct GTGCountdown: View {
    let status: GTGDayActivityNow.Status
    var dueSince: Date?

    var body: some View {
        switch status {
        case .next(let date), .held(let date, _):
            let now = Date.now   // one read: two could straddle a clock step and make an invalid range (a trap)
            Text(timerInterval: now...max(now, date), countsDown: true)
        case .due:
            if let since = dueSince {
                Text(timerInterval: since...Date.distantFuture, countsDown: false)
            } else {
                Text("Due")
            }
        default:
            EmptyView()
        }
    }
}

/// "NEXT 14:00", "PROMPT DUE", "HELD UNTIL 19:30 · Pull day at 17:30", or the day's summary.
private struct GTGStatusLine: View {
    let status: GTGDayActivityNow.Status
    let timeZone: TimeZone

    var body: some View {
        switch status {
        case .next(let date):
            ActivityEyebrow("Next prompt \(date.eddyTime(in: timeZone))")
        case .due:
            ActivityEyebrow("Prompt due")
        case .held(let until, let reason):
            ActivityEyebrow("Held until \(until.eddyTime(in: timeZone))" + (reason.map { " · \($0)" } ?? ""))
        case .finished(let summary), .outOfPrompts(let summary):
            Text(summary).font(.eddy(.body)).minimumScaleFactor(0.85)
        case .none:
            EmptyView()
        }
    }
}

/// A row per program: name and "4/9 sets · 20 reps", and its tick.
private struct GTGRows: View {
    let now: GTGDayActivityNow
    let tickSide: CGFloat
    var spacing: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(now.rows) { row in
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(.eddy(.headline)).lineLimit(1)
                        Text(row.progress).font(.eddy(.caption)).activitySecondary().lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if now.showsTicks {
                        Button(intent: LogGTGSetIntent(programId: row.id)) {
                            TickBlock(side: tickSide, caption: row.tickLabel)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Log \(row.tickLabel) \(row.name)")
                    }
                }
            }
        }
    }
}

/// The lock screen presentation, inside the 160 pt a Live Activity gets (spec §7.12): the status line sits under the
/// eyebrow beside the countdown, two programs share the room with smaller ticks, and three (or a finished day's two)
/// go side by side.
struct GTGDayLockScreen: View {
    let now: GTGDayActivityNow
    let timeZone: TimeZone

    var body: some View {
        LiveActivityLockScreen {
            GTGDayLockScreenView(now: now, timeZone: timeZone)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
    }
}

private struct GTGDayLockScreenView: View {
    let now: GTGDayActivityNow
    let timeZone: TimeZone

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    ActivityEyebrow("Grease the groove")
                    GTGStatusLine(status: now.status, timeZone: timeZone).lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                GTGCountdown(status: now.status, dueSince: now.dueSince)
                    .font(now.rows.count > 1 ? .eddy(.headline, weight: .bold) : .eddy(.countdown))
                    .lineLimit(1)
                    .frame(maxWidth: 140, alignment: .trailing)
            }
            if now.rows.count > 2 || (now.rows.count > 1 && !now.showsTicks) {
                GTGColumns(now: now, tickSide: 44)
            } else {
                // One program gets the big tick; two share the space.
                GTGRows(now: now, tickSide: now.rows.count > 1 ? 40 : 56, spacing: 4)
            }
        }
    }
}

/// Three programs side by side: name, progress and the tick in a column each.
private struct GTGColumns: View {
    let now: GTGDayActivityNow
    let tickSide: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(now.rows) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).font(.eddy(.headline)).lineLimit(1)
                    Text(row.progress).font(.eddy(.caption)).activitySecondary().lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if now.showsTicks {
                        Button(intent: LogGTGSetIntent(programId: row.id)) {
                            TickBlock(side: tickSide, caption: row.tickLabel)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Log \(row.tickLabel) \(row.name)")
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
