import SwiftData
import SwiftUI

/// The top of Today on a grease-the-groove day (notifications spec §9.7): a live countdown to today's next prompt (the
/// adaptive schedule from today's sets, pauses, holds before planned sessions and an open workout count, so it is the
/// time the pending notification really uses; never one on a later day: "Done for today" once today's sets are in,
/// "No more prompts today" when the window is over short of them, `GTGStats.today`), then a row
/// per program due today with its sets and reps against today's prompts, any hold or pause, the engine's warning, and a
/// tick that logs one set at the program's reps (`prompt_at` nil) with a haptic, a check animation and the "GTG
/// logged" sound. `TodayView` shows it as the first card while `GTGStats.dueToday` is not empty (Grey Ledger: a card
/// with the countdown to the next prompt in its label row, "3/15 sets", an ink gauge of prompts answered and the GTG
/// checkbox key).
struct GTGTodayCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<GTGProgram> { $0.active == true && $0.deletedAt == nil }, sort: \GTGProgram.createdAt)
    private var programs: [GTGProgram]
    @Query private var recent: [GTGSet]
    @Query private var settings: [UserSettings]
    @Query private var muscles: [Muscle]
    /// Plans drive holds (§9.5): re-render when they change. Holds reach back to yesterday's late sessions and ahead.
    @Query private var plans: [PlannedWorkout]
    /// Taps per program: drives the haptic and the check animation.
    @State private var ticks: [UUID: Int] = [:]
    /// The program whose tick just logged (the block shows it for a moment, and a second tap waits).
    @State private var justLogged: UUID?
    /// The minute's schedule lookups, kept across redraws (`GTGTodayLookups`).
    @State private var lookupMemo = RenderMemo<GTGTodayLookups.Key, GTGTodayLookups.Values>()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        // Day-granular bounds, so every init of the card (each Today redraw) builds the same queries: from the start of
        // the day before yesterday (≥ 48 h, covering the 36 h today's counts need in any settings time zone).
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let since = calendar.date(byAdding: .day, value: -2, to: today) ?? today.addingTimeInterval(-2 * 86_400)
        _recent = Query(filter: #Predicate<GTGSet> { $0.at >= since && $0.deletedAt == nil }, sort: \GTGSet.at, order: .reverse)
        let firstPlanDate = TodayPlanner.localDateString(since, timeZone: calendar.timeZone)
        _plans = Query(filter: #Predicate<PlannedWorkout> { $0.deletedAt == nil && $0.date >= firstPlanDate })
    }

    private var timeZone: TimeZone { settings.first.flatMap { TimeZone(identifier: $0.timezone) } ?? .current }

    var body: some View {
        let exerciseNames = Exercise.names(for: programs.map(\.exerciseId), in: context)   // one fetch
        let names = Dictionary(programs.map { ($0.id, exerciseNames[$0.exerciseId] ?? $0.exerciseId) },
                               uniquingKeysWith: { first, _ in first })
        let snapshots = programs.map { $0.snapshot(exerciseName: names[$0.id] ?? $0.exerciseId) }
        let due = GTGStats.dueToday(snapshots, now: .now, timeZone: timeZone)
        let dueIds = Set(due.map(\.id))
        let input = model.gtgScheduleInput()
        let inputVersion = model.gtgInputLoads   // bumped whenever the input is loaded again
        let sets = recent.map(\.snapshot)
        if !due.isEmpty {
            // The rows (today's counts, holds, pauses) move on once a minute; only the countdown and the "Next prompt"
            // time tick every second, so the section isn't rebuilt (and its animations restarted) every second.
            TimelineView(.periodic(from: .now, by: 60)) { minute in
                // Each lookup simulates up to 8 days of prompts: once per minute and input, not on every redraw.
                let lookups = lookupMemo.value(for: GTGTodayLookups.Key(inputVersion: inputVersion, minute: minute.date,
                                                                        programIds: dueIds, perProgram: due.count > 1)) {
                    GTGTodayLookups.compute(input: input, now: minute.date, programIds: dueIds, perProgram: due.count > 1)
                }
                let holds = lookups.holds
                let clock = GTGPromptClock(cached: lookups.next) { date in
                    input?.today(now: date, programIds: dueIds).nextPrompt
                }
                EddySection("Grease the groove", content: {
                    if model.permissions.snapshot.status == .denied {
                        Text("Notifications are off: log from here.").eddyText(.caption).foregroundStyle(.ink2)
                    }
                    ForEach(Array(programs.filter { dueIds.contains($0.id) }.enumerated()), id: \.element.id) { index, program in
                        let name = names[program.id] ?? program.exerciseId
                        if index > 0 { EddyRule(.dotted) }
                        row(program, name: name, snapshot: due.first(where: { $0.id == program.id }), sets: sets,
                            holds: holds, next: lookups.nextByProgram[program.id], target: lookups.targets[program.id] ?? 0,
                            restDay: lookups.restDay)
                        if GTGMath.pendingSuggestion(currentMax: program.currentMax, maxTestedAt: program.maxTestedAt,
                                                     repsPerSet: program.repsPerSet,
                                                     handledAt: GTGSuggestionLedger.handledAt(program.id)) != nil {
                            GTGMaxSuggestionRow(program: program, exerciseName: name)
                        }
                    }
                }, trailing: {
                    header(clock, from: minute.date, dayOver: Self.dayOver(done: lookups.done, targetMet: lookups.targetMet))
                })
            }
        }
    }

    // MARK: Header: the countdown

    /// "NEXT 29:04" in the card's label row: a system-driven timer text (no per-second redraw of the view), redrawn
    /// when its prompt passes so it moves on to the next one. VoiceOver reads the prompt's time as well. Only today's
    /// prompts count down: once none is left today it reads `dayOver` ("DONE FOR TODAY", "NO MORE PROMPTS TODAY"), and
    /// nothing otherwise (a hold or a workout to the end of the day; the row says why).
    private func header(_ clock: GTGPromptClock, from start: Date, dayOver: String?) -> some View {
        TimelineView(clock.schedule(from: start)) { context in
            let now = context.date
            let next = clock.prompt(at: now)
            HStack(spacing: 5) {
                if let next {
                    Text("Next")
                    if next > now {
                        Text(timerInterval: now...next, countsDown: true).monospacedDigit()
                    } else {
                        Text(GTGStats.countdown(to: next, now: now))
                    }
                } else if let dayOver {
                    Text(dayOver)
                }
            }
            .eddyText(.label)
            .foregroundStyle(next == nil ? EddyToken.ink2 : EddyToken.ink)
            .lineLimit(1)
            .fixedSize()
            .accessibilityElement(children: .combine)
            .accessibilityLabel(next.map { "Next prompt " + Self.when($0, now: now, timeZone: timeZone) + ", in "
                + GTGStats.countdown(to: $0, now: now) } ?? dayOver ?? "No more prompts today")
            .accessibilityIdentifier("gtgTodayHeader")
        }
    }

    /// The header once today's prompts are over (`GTGTodayStatus`): "Done for today" only with every target in, else
    /// "No more prompts today" (3/5 sets and the window closed); nil while the day is not over.
    static func dayOver(done: Bool, targetMet: Bool) -> String? {
        guard done else { return nil }
        return targetMet ? "Done for today" : "No more prompts today"
    }

    /// "14:00", or "Tue 09:00" on another day.
    static func when(_ date: Date, now: Date, timeZone: TimeZone) -> String {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))
        guard TodayPlanner.localDateString(date, timeZone: timeZone) != TodayPlanner.localDateString(now, timeZone: timeZone)
        else { return time }
        return date.formatted(Date.FormatStyle(timeZone: timeZone).weekday(.abbreviated)) + " " + time
    }

    // MARK: A program

    /// `next`: the program's own next prompt today, when the card shows more than one program.
    private func row(_ program: GTGProgram, name: String, snapshot: GTGProgramSnapshot?, sets: [GTGSetSnapshot],
                     holds: [GTGHold], next: Date?, target: Int, restDay: Bool = false) -> some View {
        let today = GTGStats.today(sets, programId: program.id, now: .now, timeZone: timeZone)
        let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
        return HStack(alignment: .center, spacing: 14) {
            NavigationLink {
                GTGProgramDetailView(program: program)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(name).eddyText(.headline).foregroundStyle(.ink)
                    Text(Self.shortProgress(today, target: target))
                        .eddyText(.caption)
                        .foregroundStyle(.ink2)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        // The full counts stay with VoiceOver.
                        .accessibilityLabel(Self.progress(today, target: target, repsPerSet: program.repsPerSet)
                                            + ", \(program.repsPerSet) per set")
                    if target > 0 {
                        EddyGauge(percent: min(100, Double(today.sets) / Double(target) * 100))
                            .padding(.top, 2)
                            .accessibilityLabel("Prompts answered")
                            .accessibilityValue("\(today.sets) of \(target)")
                    }
                    if let until = program.activePause() {
                        Text("Paused until \(until.formatted(style))").eddyText(.caption).foregroundStyle(.ink2)
                    } else if restDay {
                        Text("Paused today: rest day").eddyText(.caption).foregroundStyle(.ink2)
                    } else if let hold = GTGHoldPlanner.relevant(holds, programId: program.id, now: .now) {
                        Text(GTGHoldPlanner.describe(hold, muscleNames: muscleNames, timeZone: timeZone))
                            .eddyText(.caption).foregroundStyle(.ink2)
                    } else if let next {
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

    /// "4/9 sets"; without a target "4 sets".
    static func shortProgress(_ today: GTGDaySummary, target: Int) -> String {
        target > 0 ? "\(today.sets)/\(target) sets" : "\(today.sets) \(today.sets == 1 ? "set" : "sets")"
    }

    /// "4/9 sets · 20/45 reps today"; without a target "4 sets · 20 reps today" (VoiceOver's reading).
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

/// The next prompt as of the section's last once-a-minute redraw. Once that time has passed, the views redrawn at that
/// moment look up the one after it (once: the result is kept until it passes too), so the countdown never sits at 0:00
/// waiting for the minute.
final class GTGPromptClock {
    // An Int first, never a Date: see `NotificationCoordinator.PendingReschedule` (Xcode 27 -O miscompile).
    /// Schedule lookups made (tests check they are not repeated).
    private(set) var resolves = 0
    let cached: Date?
    private let resolve: (Date) -> Date?
    private var resolved: (at: Date, prompt: Date?)?

    init(cached: Date?, resolve: @escaping (Date) -> Date?) {
        self.cached = cached
        self.resolve = resolve
    }

    func prompt(at date: Date) -> Date? {
        guard let cached, cached <= date else { return cached }
        if let resolved, resolved.at <= date, resolved.prompt.map({ $0 > date }) ?? true { return resolved.prompt }
        resolves += 1
        let next = resolve(date)
        resolved = (date, next)
        return next
    }

    /// Redraw at `start` and when the cached prompt passes; the section's minute view rebuilds the clock after that.
    func schedule(from start: Date) -> ExplicitTimelineSchedule<[Date]> {
        .explicit([start] + [cached].compactMap { $0 }.filter { $0 > start })
    }
}

/// The Today GTG card's schedule lookups for one minute of one schedule input: the holds, today's next prompt (the
/// countdown, `GTGStats.today`: never a later day's) and whether the day is done, with several programs each one's
/// next prompt today, plus each program's daily target. Each lookup simulates the day's prompts; the card's body runs
/// on every Today redraw, so they are worked out once per minute and input instead (`RenderMemo`).
enum GTGTodayLookups {
    struct Key: Equatable {
        /// `AppModel.gtgInputLoads`: changes whenever the schedule input is loaded again.
        let inputVersion: Int
        let minute: Date
        let programIds: Set<UUID>
        let perProgram: Bool
    }

    struct Values {
        var holds: [GTGHold] = []
        var next: Date?
        /// Every program on the card is done for today (`GTGTodayStatus.isDone`).
        var done = false
        /// Every program on the card has today's target in (`GTGTodayStatus.targetMet`).
        var targetMet = false
        var nextByProgram: [UUID: Date] = [:]
        var targets: [UUID: Int] = [:]
        /// Today is a rest day and GTG pauses on rest days: no prompts, logging still works.
        var restDay = false
    }

    static func compute(input: GTGScheduleInput?, now: Date, programIds: Set<UUID>, perProgram: Bool) -> Values {
        guard let input else { return Values() }
        let today = input.today(now: now, programIds: programIds)
        var values = Values(holds: input.holds(now: now), next: today.nextPrompt, done: today.isDone,
                            targetMet: today.targetMet,
                            restDay: input.pausesForRest(on: TodayPlanner.localDateString(now, timeZone: input.timeZone)))
        for program in input.programs where programIds.contains(program.id) {
            values.targets[program.id] = GTGStats.dailyTarget(program, now: now, timeZone: input.timeZone)
            if perProgram { values.nextByProgram[program.id] = input.today(now: now, programIds: [program.id]).nextPrompt }
        }
        return values
    }
}
