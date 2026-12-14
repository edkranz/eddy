import SwiftData
import SwiftUI

/// The top of Today on a grease-the-groove day (notifications spec §9.7): a live countdown to today's next prompt (the
/// adaptive schedule from today's sets, pauses, holds before planned sessions and an open workout count, so it is the
/// time the pending notification really uses; never one on a later day; "Due since 09:00" while a prompt waits for an
/// answer; "Done for today" once nothing more fits, with "· 6 of 9 planned" when several programs are short of the
/// plan, `GTGStats.today`; one program's row reads "3/5 sets" instead), then a row
/// per program due today with its sets and reps against today's prompts, any hold or pause, the engine's warning, and a
/// tick that logs one set at the program's reps (`prompt_at` nil) with a haptic, a check animation and the "GTG
/// logged" sound. `TodayView` shows it as the first card while `GTGStats.dueToday` is not empty (Grey Ledger: a card
/// with the countdown to the next prompt in its label row, "3/15 sets", an ink gauge of prompts answered and the GTG
/// checkbox key). The label row is the title with the status beside it while both fit on one line, else the status
/// wraps under the title (`EddyListHeader`): a long status never squeezes the title.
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
    /// The program whose tick was held and asked for "Log custom reps…".
    @State private var customRepsProgram: GTGProgram?
    @State private var customRepsText = ""
    /// The program whose tick just logged (the block shows it for a moment, and a second tap waits).
    @State private var justLogged: UUID?
    /// The minute's schedule lookups, kept across redraws (`GTGTodayLookups`).
    @State private var lookupMemo = RenderMemo<GTGTodayLookups.Key, GTGTodayLookups.Values>()
    /// The program whose "Max test due" row was tapped: its max-test sheet is up (spec §6).
    @State private var testingMax: GTGProgram?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        // Day-granular bounds, so every init of the card (each Today redraw) builds the same queries: from the start of
        // the day before yesterday (≥ 48 h, covering the 36 h today's counts need in any settings time zone).
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let since = calendar.date(byAdding: .day, value: -2, to: today) ?? today.addingTimeInterval(-2 * 86_400)
        _recent = Query(filter: #Predicate<GTGSet> { $0.at >= since && $0.deletedAt == nil }, sort: \GTGSet.at, order: .reverse)
        let firstPlanDate = DayKey.string(since, timeZone: calendar.timeZone)
        _plans = Query(filter: #Predicate<PlannedWorkout> { $0.deletedAt == nil && $0.date >= firstPlanDate })
    }

    private var timeZone: TimeZone { settings.first.flatMap { TimeZone(identifier: $0.timezone) } ?? .current }

    var body: some View {
        let exerciseNames = Exercise.names(for: programs.map(\.exerciseId), in: context)   // one fetch
        let names = Dictionary(programs.map { ($0.id, exerciseNames[$0.exerciseId] ?? $0.exerciseId) },
                               uniquingKeysWith: { first, _ in first })
        let day = DayKey.string(.now, timeZone: timeZone)
        let snapshots = programs.map { $0.todaySnapshot(exerciseName: names[$0.id] ?? $0.exerciseId, day: day) }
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
                EddySection("Grease the groove", content: {
                    if model.permissions.snapshot.status == .denied {
                        Text("Notifications are off: log from here.").eddyText(.caption).foregroundStyle(.ink2)
                    }
                    EddyRowStack(programs.filter { dueIds.contains($0.id) }) { program in
                        let name = names[program.id] ?? program.exerciseId
                        // The program and its max-test suggestion are one row.
                        VStack(alignment: .leading, spacing: 0) {
                            row(program, name: name, snapshot: due.first(where: { $0.id == program.id }), sets: sets,
                                holds: holds, day: lookups.dayStates[program.id], next: lookups.nextByProgram[program.id],
                                restDay: lookups.restDay)
                            if !lookups.restDay, program.activePause() == nil,
                               GTGHoldPlanner.relevant(holds, programId: program.id, now: minute.date) != nil {
                                EddyButton("Ignore hold today", kind: .secondary) { model.ignoreGTGHoldToday(program) }
                                    .padding(.bottom, EddyLayout.rowPad)
                            }
                            if GTGMath.pendingSuggestion(currentMax: program.currentMax, maxTestedAt: program.maxTestedAt,
                                                         repsPerSet: program.repsPerSet,
                                                         handledAt: GTGSuggestionLedger.handledAt(program.id)) != nil {
                                GTGMaxSuggestionRow(program: program, exerciseName: name)
                            }
                            if program.maxTestDue() {
                                GTGMaxTestDueRow(exerciseId: program.exerciseId, exerciseName: name,
                                                 intervalDays: program.maxTestIntervalDays) { testingMax = program }
                            }
                        }
                    }
                }, trailing: {
                    header(prompt: lookups.dueSince ?? lookups.next, from: minute.date,
                           dayOver: Self.dayOver(isDone: lookups.done, done: lookups.setsDone, planned: lookups.setsPlanned,
                                                 programCount: due.count))
                })
            }
            .eddySheet(item: $testingMax) { program in
                NavigationStack { GTGMaxTestSheet(program: program, exerciseName: names[program.id] ?? program.exerciseId) }
            }
            .alert("Log custom reps", isPresented: Binding(get: { customRepsProgram != nil },
                                                           set: { if !$0 { customRepsProgram = nil } })) {
                TextField("Reps", text: $customRepsText).keyboardType(.numberPad)
                Button("Log") {
                    if let program = customRepsProgram, let reps = Self.customReps(customRepsText) {
                        let id = program.id
                        ticks[id] = (ticks[id] ?? 0) + 1
                        SoundEffects.shared.play(.gtgLogged)
                        Task { await model.logGTGSetNow(programId: id, reps: reps) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("How many reps did you do? It logs as one set.")
            }
        }
    }

    /// The reps typed into the hold menu's alert: a whole number from 1 to 200; anything else logs nothing.
    static func customReps(_ text: String) -> Int? {
        guard let reps = Int(text.trimmingCharacters(in: .whitespaces)),
              (1...GTGActionParser.maxReps).contains(reps) else { return nil }
        return reps
    }

    // MARK: Header: the countdown

    /// What the header shows (spec §4 D): a countdown to today's next prompt, "Due since 09:00" for a prompt still
    /// waiting for an answer (it holds; no new countdown starts), the ended day's line, or nothing (a hold or a workout
    /// to the end of the day; the row says why).
    enum Header: Equatable {
        case countdown(to: Date), due(since: Date), over(String), none
    }

    /// `prompt`: the due prompt, else today's next one. A prompt that has passed is due: by then it was sent and nothing
    /// answered it.
    static func headerState(prompt: Date?, now: Date, dayOver: String?) -> Header {
        if let prompt { return prompt > now ? .countdown(to: prompt) : .due(since: prompt) }
        return dayOver.map(Header.over) ?? .none
    }

    /// "Due since 09:00".
    static func dueText(since: Date, timeZone: TimeZone) -> String {
        "Due since " + since.eddyTime(in: timeZone)
    }

    /// "NEXT 29:04" in the card's label row: a system-driven timer text (no per-second redraw of the view), redrawn
    /// when its prompt passes, which then reads "DUE SINCE 09:00" until a set or a skip answers it. VoiceOver reads the
    /// prompt's time as well. Only today's prompts count down: once nothing more fits today it reads `dayOver`.
    private func header(prompt: Date?, from start: Date, dayOver: String?) -> some View {
        TimelineView(.explicit([start] + [prompt].compactMap { $0 }.filter { $0 > start })) { context in
            let now = context.date
            let state = Self.headerState(prompt: prompt, now: now, dayOver: dayOver)
            HStack(spacing: 5) {
                switch state {
                case .countdown(let next):
                    Text("Next")
                    Text(timerInterval: now...next, countsDown: true).monospacedDigit()
                case .due(let since):
                    Text(Self.dueText(since: since, timeZone: timeZone))
                case .over(let text):
                    Text(text)
                case .none:
                    EmptyView()
                }
            }
            .eddyText(.label)
            .foregroundStyle(Self.isActive(state) ? EddyToken.ink : EddyToken.ink2)
            // No fixed size: a status wider than the card wraps under the title (`EddyListHeader`).
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityLabel(state, now: now))
            .accessibilityIdentifier("gtgTodayHeader")
        }
    }

    private static func isActive(_ state: Header) -> Bool {
        switch state {
        case .countdown, .due: true
        case .over, .none: false
        }
    }

    private func accessibilityLabel(_ state: Header, now: Date) -> String {
        switch state {
        case .countdown(let next):
            "Next prompt " + Self.when(next, now: now, timeZone: timeZone) + ", in " + GTGStats.countdown(to: next, now: now)
        case .due(let since): "Prompt due since " + since.eddyTime(in: timeZone)
        case .over(let text): text
        case .none: "No more prompts today"
        }
    }

    /// The header once nothing more fits today (`GTGTodayStatus.isDone`): "Done for today", and with the plan not
    /// reached "Done for today · 6 of 9 planned" (not a failure: the window closed, or the sets came late); nil while
    /// the day goes on.
    /// With one program on the card the header stays "Done for today": its row already reads "3/5 sets".
    static func dayOver(isDone: Bool, done: Int, planned: Int, programCount: Int) -> String? {
        guard isDone else { return nil }
        guard programCount != 1, planned > 0, done < planned else { return "Done for today" }
        return "Done for today · \(done) of \(planned) planned"
    }

    /// "14:00", or "Tue 09:00" on another day.
    static func when(_ date: Date, now: Date, timeZone: TimeZone) -> String {
        DayKey.string(date, timeZone: timeZone) == DayKey.string(now, timeZone: timeZone)
            ? date.eddyTime(in: timeZone) : date.eddyWeekdayTime(in: timeZone)
    }

    // MARK: A program

    /// `day`: the program's state today (planned, still fit, a due prompt). `next`: its own next prompt today, when the
    /// card shows more than one program.
    private func row(_ program: GTGProgram, name: String, snapshot: GTGProgramSnapshot?, sets: [GTGSetSnapshot],
                     holds: [GTGHold], day: GTGDayState?, next: Date?, restDay: Bool = false) -> some View {
        let today = GTGStats.today(sets, programId: program.id, now: .now, timeZone: timeZone)
        let target = day?.planned ?? 0
        return HStack(alignment: .center, spacing: 14) {
            NavigationLink {
                GTGProgramDetailView(program: program)
            } label: {
                // The progress animates and the gauge is no text: they stack under the row in its detail style.
                VStack(alignment: .leading, spacing: 2) {
                    EddyRow(name)
                    Text(Self.shortProgress(today, target: target, stillFit: day?.stillFit))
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
                        Text("Paused until \(until.eddyTime(in: timeZone))")
                    } else if restDay {
                        Text("Paused today: rest day")
                    } else if let hold = GTGHoldPlanner.relevant(holds, programId: program.id, now: .now) {
                        Text(GTGHoldPlanner.describe(hold, muscleNames: muscleNames, timeZone: timeZone))
                    } else if let due = day?.due {
                        Text(Self.dueText(since: due, timeZone: timeZone))
                    } else if let next {
                        Text("Next " + Self.when(next, now: .now, timeZone: timeZone))
                    }
                    if let note = shortNote(snapshot, sets: sets) {
                        Text(note)
                    }
                    if let warning = warnings[program.id.wireString] {
                        EddyWarning(warning, style: .caption)
                    }
                }
                .eddyRowDetail()
                .eddyRowTapArea()
            }
            .buttonStyle(.plain)
            tick(program, name: name)
        }
    }

    /// Fit the window (§9.8): while today's window is open, how many of the day's sets no longer fit at the minimum
    /// spacing.
    private func shortNote(_ snapshot: GTGProgramSnapshot?, sets: [GTGSetSnapshot]) -> String? {
        guard let snapshot, snapshot.scheduleMode == .fitWindow,
              let close = PlanTime.instant(date: DayKey.string(.now, timeZone: timeZone),
                                           startTime: snapshot.windowEnd, timeZone: timeZone),
              Date.now < close else { return nil }
        return GTGProgramSummary.shortNote(snapshot, schedule: GTGStats.daySchedule(snapshot, sets: sets, now: .now,
                                                                                      timeZone: timeZone))
    }

    /// "4/9 sets"; without a target "4 sets"; "3 done · 3 more fit · 9 planned" once the plan is out of reach.
    static func shortProgress(_ today: GTGDaySummary, target: Int, stillFit: Int? = nil) -> String {
        GTGProgressText.sets(done: today.sets, stillFit: stillFit, planned: target)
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
        // Hold for the other ways to answer: a different number of reps, or take the last set back.
        .contextMenu {
            Button("Log custom reps…") {
                customRepsText = ""
                customRepsProgram = program
            }
            Button("Remove last set", role: .destructive) {
                Task { await model.removeLastGTGSet(programId: program.id) }
            }
        }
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
        /// The earliest prompt still waiting for an answer (spec §4 D).
        var dueSince: Date?
        /// Each program's state today: planned, still fit, its due prompt.
        var dayStates: [UUID: GTGDayState] = [:]
        /// Done sets and planned sets across the card's programs (the ended day's "6 of 9 planned").
        var setsDone: Int { dayStates.values.reduce(0) { $0 + $1.done } }
        var setsPlanned: Int { dayStates.values.reduce(0) { $0 + $1.planned } }
        /// Today is a rest day and GTG pauses on rest days: no prompts, logging still works.
        var restDay = false
    }

    static func compute(input: GTGScheduleInput?, now: Date, programIds: Set<UUID>, perProgram: Bool) -> Values {
        guard let input else { return Values() }
        let today = input.today(now: now, programIds: programIds)
        var values = Values(holds: input.holds(now: now), next: today.nextPrompt, done: today.isDone,
                            targetMet: today.targetMet, dueSince: today.dueSince,
                            dayStates: input.dayStates(now: now, programIds: programIds),
                            restDay: input.pausesForRest(on: DayKey.string(now, timeZone: input.timeZone)))
        for program in input.programs where programIds.contains(program.id) {
            values.targets[program.id] = GTGStats.dailyTarget(program, now: now, timeZone: input.timeZone)
            if perProgram { values.nextByProgram[program.id] = input.today(now: now, programIds: [program.id]).nextPrompt }
        }
        return values
    }
}
