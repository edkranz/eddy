import SwiftData
import SwiftUI

/// The top of Today on a grease-the-groove day (notifications spec §9.7): a live countdown to the next prompt (the
/// adaptive schedule from today's sets, pauses, holds before planned sessions and an open workout count, so it is the
/// time the pending notification really uses), then a row
/// per program due today with its sets and reps against today's prompts, any hold or pause, the engine's warning, and a
/// tick that logs one set at the program's reps (`prompt_at` nil) with a haptic, a check animation and the "GTG
/// logged" sound. `TodayView` shows it as the first section while `GTGStats.dueToday` is not empty (Grey Ledger: a
/// section with the `countdown`, an ink gauge of prompts answered and the green GTG checkbox).
struct GTGTodayCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<GTGProgram> { $0.active == true && $0.deletedAt == nil }, sort: \GTGProgram.createdAt)
    private var programs: [GTGProgram]
    @Query private var recent: [GTGSet]
    @Query private var settings: [UserSettings]
    @Query private var muscles: [Muscle]
    /// Plans drive holds (§9.5): re-render when they change.
    @Query(filter: #Predicate<PlannedWorkout> { $0.deletedAt == nil }) private var plans: [PlannedWorkout]
    /// Taps per program: drives the haptic and the check animation.
    @State private var ticks: [UUID: Int] = [:]
    /// The program whose tick just logged (the block shows it for a moment, and a second tap waits).
    @State private var justLogged: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        let since = Date.now.addingTimeInterval(-36 * 3600)
        _recent = Query(filter: #Predicate<GTGSet> { $0.at >= since && $0.deletedAt == nil }, sort: \GTGSet.at, order: .reverse)
    }

    private var timeZone: TimeZone { settings.first.flatMap { TimeZone(identifier: $0.timezone) } ?? .current }

    var body: some View {
        let names = Dictionary(programs.map { ($0.id, GTGExerciseNames.name(for: $0.exerciseId, in: context)) },
                               uniquingKeysWith: { first, _ in first })
        let snapshots = programs.map { $0.snapshot(exerciseName: names[$0.id] ?? $0.exerciseId) }
        let due = GTGStats.dueToday(snapshots, now: .now, timeZone: timeZone)
        let dueIds = Set(due.map(\.id))
        let input = model.gtgScheduleInput()
        let sets = recent.map(\.snapshot)
        if !due.isEmpty {
            // The rows (today's counts, holds, pauses) move on once a minute; only the countdown and the "Next prompt"
            // time tick every second, so the section isn't rebuilt (and its animations restarted) every second.
            TimelineView(.periodic(from: .now, by: 60)) { minute in
                let holds = input?.holds(now: minute.date) ?? []
                let clock = GTGPromptClock(cached: input?.nextPrompt(now: minute.date, programIds: dueIds)) { date in
                    input?.nextPrompt(now: date, programIds: dueIds)
                }
                EddySection("Grease the groove", content: {
                    header(clock)
                    ForEach(programs.filter { dueIds.contains($0.id) }, id: \.id) { program in
                        let name = names[program.id] ?? program.exerciseId
                        EddyRule(.hairline)
                        row(program, name: name, snapshot: due.first(where: { $0.id == program.id }), sets: sets,
                            holds: holds, input: input, showsNext: due.count > 1)
                        if GTGMath.pendingSuggestion(currentMax: program.currentMax, maxTestedAt: program.maxTestedAt,
                                                     repsPerSet: program.repsPerSet,
                                                     handledAt: GTGSuggestionLedger.handledAt(program.id)) != nil {
                            GTGMaxSuggestionRow(program: program, exerciseName: name)
                        }
                    }
                }, trailing: {
                    TimelineView(.periodic(from: .now, by: 1)) { second in
                        if let next = clock.prompt(at: second.date) {
                            Text("Next prompt " + Self.when(next, now: second.date, timeZone: timeZone))
                                .eddyText(.micro)
                                .foregroundStyle(.ink2)
                        }
                    }
                })
            }
        }
    }

    // MARK: Header: the countdown

    /// The countdown: the only part of the section that redraws every second.
    private func header(_ clock: GTGPromptClock) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { second in
            let now = second.date
            let next = clock.prompt(at: now)
            VStack(alignment: .leading, spacing: 4) {
                if let next {
                    Text(GTGStats.countdown(to: next, now: now))
                        .eddyText(.countdown)
                        .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                } else {
                    Text("No prompts scheduled").eddyText(.body).foregroundStyle(.ink2)
                }
                if model.permissions.snapshot.status == .denied {
                    Text("Notifications are off: log from here.").eddyText(.caption).foregroundStyle(.ink2)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(next.map { "Next prompt " + Self.when($0, now: now, timeZone: timeZone) + ", in "
                + GTGStats.countdown(to: $0, now: now) } ?? "No prompts scheduled")
            .accessibilityIdentifier("gtgTodayHeader")
        }
    }

    /// "14:00", or "Tue 09:00" on another day.
    static func when(_ date: Date, now: Date, timeZone: TimeZone) -> String {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))
        guard TodayPlanner.localDateString(date, timeZone: timeZone) != TodayPlanner.localDateString(now, timeZone: timeZone)
        else { return time }
        return date.formatted(Date.FormatStyle(timeZone: timeZone).weekday(.abbreviated)) + " " + time
    }

    // MARK: A program

    private func row(_ program: GTGProgram, name: String, snapshot: GTGProgramSnapshot?, sets: [GTGSetSnapshot],
                     holds: [GTGHold], input: GTGScheduleInput?, showsNext: Bool) -> some View {
        let today = GTGStats.today(sets, programId: program.id, now: .now, timeZone: timeZone)
        let target = snapshot.map { GTGStats.dailyTarget($0, now: .now, timeZone: timeZone) } ?? 0
        let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
        return HStack(alignment: .center, spacing: 14) {
            NavigationLink {
                GTGProgramDetailView(program: program)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(name).eddyText(.headline).foregroundStyle(.ink)
                    Text(Self.progress(today, target: target, repsPerSet: program.repsPerSet)
                         + " · \(program.repsPerSet) per set")
                        .eddyText(.caption)
                        .foregroundStyle(.ink2)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                    if target > 0 {
                        HStack(spacing: 8) {
                            EddyGauge(percent: min(100, Double(today.sets) / Double(target) * 100))
                            Text("\(today.sets) of \(target)")
                                .eddyText(.caption)
                                .foregroundStyle(.ink2)
                                .fixedSize()
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Prompts answered")
                        .accessibilityValue("\(today.sets) of \(target)")
                    }
                    if let until = program.activePause() {
                        Text("Paused until \(until.formatted(style))").eddyText(.caption).foregroundStyle(.ink2)
                    } else if let hold = GTGHoldPlanner.relevant(holds, programId: program.id, now: .now) {
                        Text(GTGHoldPlanner.describe(hold, muscleNames: muscleNames, timeZone: timeZone))
                            .eddyText(.caption).foregroundStyle(.ink2)
                    } else if showsNext, let next = input?.nextPrompt(now: .now, programIds: [program.id]) {
                        Text("Next " + Self.when(next, now: .now, timeZone: timeZone))
                            .eddyText(.caption).foregroundStyle(.ink2)
                    }
                    if let note = shortNote(snapshot, sets: sets) {
                        Text(note).eddyText(.caption).foregroundStyle(.ink2)
                    }
                    if let warning = warnings[program.id.wireString] {
                        EddyWarning(warning, style: .caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            tick(program, name: name)
        }
        .padding(.vertical, EddyLayout.rowPad)
    }

    /// Fit the window (§9.8): while today's window is open, how many of the day's sets no longer fit at the minimum
    /// spacing.
    private func shortNote(_ snapshot: GTGProgramSnapshot?, sets: [GTGSetSnapshot]) -> String? {
        guard let snapshot, snapshot.scheduleMode == .fitWindow,
              let close = PlanTime.instant(date: TodayPlanner.localDateString(.now, timeZone: timeZone),
                                           startTime: snapshot.windowEnd, timeZone: timeZone),
              Date.now < close else { return nil }
        return GTGProgramSummary.shortNote(snapshot, schedule: GTGStats.daySchedule(snapshot, sets: sets, now: .now,
                                                                                      timeZone: timeZone))
    }

    /// "4/9 sets · 20/45 reps today"; without a target "4 sets · 20 reps today".
    static func progress(_ today: GTGDaySummary, target: Int, repsPerSet: Int) -> String {
        guard target > 0 else { return GTGProgramSummary.today(today) }
        return "\(today.sets)/\(target) sets · \(today.reps)/\(target * repsPerSet) reps today"
    }

    /// The GTG checkbox (Grey Ledger §7.3): each tap logs one set at the program's reps; the box fills green for
    /// 1.2 s, then empties, ready for the next set. A second tap in that window is ignored.
    private func tick(_ program: GTGProgram, name: String) -> some View {
        let logged = justLogged == program.id
        let count = ticks[program.id] ?? 0
        return EddyCheckbox(isOn: logged, variant: .large, caption: "+\(program.repsPerSet)",
                            // A repeatable action, not a state: no "not done" while it waits for the next set.
                            label: "Log \(program.repsPerSet) \(name)", value: logged ? "logged" : "") {
            log(program)
        }
        .loggedHaptic(trigger: count) { old, new in new > old }
        .accessibilityIdentifier("gtgTick-\(name)")
    }

    private var muscleNames: [String: String] {
        Dictionary(muscles.map { ($0.id, $0.name.lowercased()) }, uniquingKeysWith: { first, _ in first })
    }

    /// The engine's pre-session warning per program (`TrainingState.gtg[].warning`, M8).
    private var warnings: [String: String] {
        Dictionary((model.trainingState.state?.gtg ?? []).compactMap { entry in entry.warning.map { (entry.programId, $0) } },
                   uniquingKeysWith: { first, _ in first })
    }

    private func log(_ program: GTGProgram) {
        let id = program.id
        guard justLogged != id else { return }   // the box is still green: one set per tap
        ticks[id] = (ticks[id] ?? 0) + 1
        justLogged = id
        SoundEffects.shared.play(.gtgLogged)
        Task { await model.logGTGSetNow(programId: id) }
        // Green for 1.2 s from the tap, however long the sync after the log takes (offline it can take seconds).
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            if justLogged == id { justLogged = nil }
        }
    }
}

/// The next prompt as of the section's last once-a-minute redraw. Once that time has passed, the per-second views look
/// up the one after it themselves, so the countdown never sits at 0:00 waiting for the minute.
private struct GTGPromptClock {
    let cached: Date?
    let resolve: (Date) -> Date?

    func prompt(at date: Date) -> Date? {
        guard let cached, cached <= date else { return cached }
        return resolve(date)
    }
}
