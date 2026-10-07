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
            LiveActivityLockScreen {
                GTGDayLockScreenView(now: GTGDayActivityNow.make(context.state, isStale: context.isStale),
                                     timeZone: TimeZone(identifier: context.attributes.timezone) ?? .current)
                    .padding(16)
            }
        } dynamicIsland: { context in
            let now = GTGDayActivityNow.make(context.state, isStale: context.isStale)
            let timeZone = TimeZone(identifier: context.attributes.timezone) ?? .current
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ActivityEyebrow("Grease the groove").padding(.leading, 4).islandStyle()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    GTGCountdown(status: now.status)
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
                        GTGCountdown(status: now.status).font(.eddy(.caption, weight: .bold)).frame(maxWidth: 44)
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
        case .due: "bell"
        case .next, .none: "repeat"
        }
    }
}

/// The countdown to the next prompt; "Due" once it has passed; nothing otherwise.
private struct GTGCountdown: View {
    let status: GTGDayActivityNow.Status

    var body: some View {
        switch status {
        case .next(let date):
            Text(timerInterval: Date.now...max(Date.now, date), countsDown: true)
        case .due:
            Text("Due")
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
        let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
        switch status {
        case .next(let date):
            ActivityEyebrow("Next prompt \(date.formatted(style))")
        case .due:
            ActivityEyebrow("Prompt due")
        case .held(let until, let reason):
            ActivityEyebrow("Held until \(until.formatted(style))" + (reason.map { " · \($0)" } ?? ""))
        case .finished(let summary):
            Text(summary).font(.eddy(.body))
        case .none:
            EmptyView()
        }
    }
}

/// A row per program: name and "4/9 sets · 20 reps", and its tick.
private struct GTGRows: View {
    let now: GTGDayActivityNow
    let tickSide: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(now.rows) { row in
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(.eddy(.headline)).lineLimit(1)
                        Text(row.progress).font(.eddy(.caption)).foregroundStyle(.ink2).lineLimit(1)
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

private struct GTGDayLockScreenView: View {
    let now: GTGDayActivityNow
    let timeZone: TimeZone

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                ActivityEyebrow("Grease the groove")
                Spacer()
                GTGCountdown(status: now.status).font(.eddy(.countdown))
            }
            GTGStatusLine(status: now.status, timeZone: timeZone)
            // One program gets the big tick; more share the space.
            GTGRows(now: now, tickSide: now.rows.count > 1 ? 48 : 60)
        }
    }
}
