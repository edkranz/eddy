import SwiftData
import SwiftUI

/// Today tab: next prompt, today's sets/reps per program, quick log, the engine's GTG warning and any max suggestion.
/// Shown as a List section by `TodayView` while an active program exists.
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

    init() {
        let since = Date.now.addingTimeInterval(-36 * 3600)
        _recent = Query(filter: #Predicate<GTGSet> { $0.at >= since && $0.deletedAt == nil }, sort: \GTGSet.at, order: .reverse)
    }

    private var timeZone: TimeZone { settings.first.flatMap { TimeZone(identifier: $0.timezone) } ?? .current }

    var body: some View {
        if !programs.isEmpty {
            let snapshots = recent.map(\.snapshot)
            let names = Dictionary(uniqueKeysWithValues: programs.map { ($0.id, GTGExerciseNames.name(for: $0.exerciseId, in: context)) })
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Grease the groove", systemImage: "bell.badge").font(.headline)
                    Spacer()
                    if let next = GTGStats.nextPrompt(for: programs.map { $0.snapshot(exerciseName: names[$0.id] ?? $0.exerciseId) },
                                                      now: .now, timeZone: timeZone) {
                        Text("Next \(next.formatted(date: .omitted, time: .shortened))").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if model.permissions.snapshot.status == .denied {
                    Text("Notifications are off: log from here.").font(.caption).foregroundStyle(.secondary)
                }
                let holds = (try? GTGScheduleInput.load(from: context))?.holds(now: .now) ?? []
                ForEach(programs, id: \.id) { program in
                    let today = GTGStats.today(snapshots, programId: program.id, now: .now, timeZone: timeZone)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            NavigationLink {
                                GTGProgramDetailView(program: program)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(names[program.id] ?? program.exerciseId).font(.subheadline.weight(.semibold))
                                    Text("\(today.sets) sets · \(today.reps) reps today").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("+\(program.repsPerSet)") { log(program) }
                                .buttonStyle(.borderedProminent)
                                .accessibilityLabel("Log \(program.repsPerSet) \(names[program.id] ?? "")")
                        }
                        if let until = program.activePause() {
                            Label("Paused until \(until.formatted(date: .omitted, time: .shortened))", systemImage: "pause.circle")
                                .font(.caption).foregroundStyle(.secondary)
                        } else if let hold = GTGHoldPlanner.relevant(holds, programId: program.id, now: .now) {
                            Label(GTGHoldPlanner.describe(hold, muscleNames: muscleNames, timeZone: timeZone), systemImage: "hand.raised")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let warning = warnings[program.id.wireString] {
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        GTGMaxSuggestionRow(program: program, exerciseName: names[program.id] ?? program.exerciseId)
                    }
                }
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
        context.insert(GTGSet(programId: program.id, exerciseId: program.exerciseId, reps: program.repsPerSet, status: .done, at: .now))
        try? context.save()
        Task { await model.syncAfterGTGLog() }
    }
}
