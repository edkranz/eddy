import SwiftData
import SwiftUI

/// The top of Today on a grease-the-groove day (notifications spec §9.7): a live countdown to the next prompt (the
/// adaptive schedule from today's sets, pauses, holds before planned sessions and an open workout count, so it is the
/// time the pending notification really uses), then a row
/// per program due today with its sets and reps against today's prompts, any hold or pause, the engine's warning, and a
/// tick that logs one set at the program's reps (`prompt_at` nil) with a haptic, a check animation and the "GTG
/// logged" sound. `TodayView` shows it as the first List section while `GTGStats.dueToday` is not empty; each piece
/// below is its own row.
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
        let input = try? GTGScheduleInput.load(from: context)
        let holds = input?.holds(now: .now) ?? []
        let sets = recent.map(\.snapshot)
        if !due.isEmpty {
            header(input: input, programIds: dueIds)
            ForEach(programs.filter { dueIds.contains($0.id) }, id: \.id) { program in
                let name = names[program.id] ?? program.exerciseId
                row(program, name: name, snapshot: due.first(where: { $0.id == program.id }), sets: sets, holds: holds,
                    input: input, showsNext: due.count > 1)
                if GTGMath.pendingSuggestion(currentMax: program.currentMax, maxTestedAt: program.maxTestedAt,
                                             repsPerSet: program.repsPerSet,
                                             handledAt: GTGSuggestionLedger.handledAt(program.id)) != nil {
                    GTGMaxSuggestionRow(program: program, exerciseName: name)
                }
            }
        }
    }

    // MARK: Header: the countdown

    private func header(input: GTGScheduleInput?, programIds: Set<UUID>) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let now = timeline.date
            let next = input?.nextPrompt(now: now, programIds: programIds)
            VStack(alignment: .leading, spacing: 6) {
                Text("GREASE THE GROOVE")
                    .font(.caption2.monospaced().weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline) {
                    Text(next.map { "Next prompt " + Self.when($0, now: now, timeZone: timeZone) } ?? "No prompts scheduled")
                        .font(.subheadline)
                    Spacer(minLength: 8)
                    if let next {
                        Text(GTGStats.countdown(to: next, now: now))
                            .font(.title2.monospacedDigit().weight(.semibold))
                            .contentTransition(.numericText(countsDown: true))
                    }
                }
                if model.permissions.snapshot.status == .denied {
                    Text("Notifications are off: log from here.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("gtgTodayHeader")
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
                    Text(name).font(.body.weight(.semibold))
                    Text(Self.progress(today, target: target, repsPerSet: program.repsPerSet))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                    if target > 0 {
                        ProgressView(value: min(1, Double(today.sets) / Double(target)))
                            .progressViewStyle(.linear)
                            .tint(.primary)
                            .scaleEffect(x: 1, y: 0.5, anchor: .center)
                    }
                    if let until = program.activePause() {
                        Label("Paused until \(until.formatted(style))", systemImage: "pause")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let hold = GTGHoldPlanner.relevant(holds, programId: program.id, now: .now) {
                        Label(GTGHoldPlanner.describe(hold, muscleNames: muscleNames, timeZone: timeZone), systemImage: "hand.raised")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if showsNext, let next = input?.nextPrompt(now: .now, programIds: [program.id]) {
                        Text("Next " + Self.when(next, now: .now, timeZone: timeZone))
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    if let note = shortNote(snapshot, sets: sets) {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                    if let warning = warnings[program.id.wireString] {
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            tick(program, name: name)
        }
        .padding(.vertical, 4)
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

    /// The inverse block: a check over "+5". One tap logs one set.
    private func tick(_ program: GTGProgram, name: String) -> some View {
        let logged = justLogged == program.id
        let count = ticks[program.id] ?? 0
        return Button {
            log(program)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: "checkmark")
                    .font(.title3.weight(.bold))
                    .symbolEffect(.bounce, value: count)
                Text("+\(program.repsPerSet)").font(.caption.monospaced().weight(.semibold))
            }
            .frame(width: 60, height: 56)
        }
        .buttonStyle(TickBlockButtonStyle(filled: !logged))
        .scaleEffect(logged ? 1.08 : 1)
        .animation(.spring(response: 0.28, dampingFraction: 0.5), value: logged)
        .successHaptic(trigger: count) { old, new in new > old }
        .disabled(logged)
        .accessibilityLabel("Log \(program.repsPerSet) \(name)")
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
        ticks[id] = (ticks[id] ?? 0) + 1
        justLogged = id
        SoundEffects.shared.play(.gtgLogged)
        Task {
            await model.logGTGSetNow(programId: id)
            try? await Task.sleep(for: .milliseconds(700))
            if justLogged == id { justLogged = nil }
        }
    }
}

/// The primary action as an inverse block (the monochrome redesign): primary fill with a background-coloured glyph;
/// outlined for a moment after it logged.
struct TickBlockButtonStyle: ButtonStyle {
    var filled = true

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return configuration.label
            .foregroundStyle(filled ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
            .background {
                if filled {
                    shape.fill(.primary)
                } else {
                    shape.strokeBorder(.primary, lineWidth: 1)
                }
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
